import Foundation

/// One finished run of the Antigravity CLI. Its output is kept as bytes for the mapper and is never logged.
struct AntigravityCommandResult: Sendable, Equatable {
    var exitCode: Int32
    var standardOutput: Data
    var standardError: Data
}

enum AntigravityCommandError: Error, Equatable {
    /// The command did not finish within its time limit and was killed.
    case timedOut
    /// The command wrote more than the reader keeps, so it was killed.
    case outputTooLarge
    /// The command could not be started.
    case couldNotStart
    /// The read was cancelled and the command killed.
    case cancelled
}

/// Runs the official, unmodified Antigravity CLI as a child process. OpenUsage never reads the CLI's own
/// sign-in, its files, or its Keychain items: the CLI reads its own account and answers.
protocol AntigravityCommandRunner: Sendable {
    func run(_ arguments: [String], timeout: TimeInterval) async throws -> AntigravityCommandResult
}

/// The real runner. Every run is bounded three ways: a wall-clock limit, a cap on each output stream, and
/// cancellation. A second reader waits for the first rather than starting a second process, so two reads
/// can never overlap.
struct ProcessAntigravityCommandRunner: AntigravityCommandRunner {
    /// The CLI's own sign-in lives under the user's home, so the child inherits this process's
    /// environment. Only its self-update is turned off, so a usage read never replaces the binary.
    static let environmentOverrides = ["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]
    static let defaultMaximumStandardOutputBytes = 256 * 1024
    static let defaultMaximumStandardErrorBytes = 16 * 1024
    /// How long a killed process gets to exit before it is killed outright.
    static let killGrace: TimeInterval = 1

    var executable: URL
    var maximumStandardOutputBytes = Self.defaultMaximumStandardOutputBytes
    var maximumStandardErrorBytes = Self.defaultMaximumStandardErrorBytes

    func run(_ arguments: [String], timeout: TimeInterval) async throws -> AntigravityCommandResult {
        let run = ProcessRun(
            executable: executable,
            arguments: arguments,
            maximumStandardOutputBytes: maximumStandardOutputBytes,
            maximumStandardErrorBytes: maximumStandardErrorBytes
        )
        return try await withTaskCancellationHandler {
            try await AntigravityRunGate.shared.run { try await run.start(timeout: timeout) }
        } onCancel: {
            run.cancel()
        }
    }
}

/// One CLI process at a time. A caller that arrives while a run is in flight waits for that run and takes
/// its answer, so a manual refresh during an automatic one never starts a second `agy`.
actor AntigravityRunGate {
    static let shared = AntigravityRunGate()
    private var inFlight: Task<AntigravityCommandResult, Error>?

    func run(_ operation: @escaping @Sendable () async throws -> AntigravityCommandResult) async throws -> AntigravityCommandResult {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await operation() }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }
}

private final class ProcessRun: @unchecked Sendable {
    private let executable: URL
    private let arguments: [String]
    private let maximumStandardOutputBytes: Int
    private let maximumStandardErrorBytes: Int
    private let process = Process()
    private let standardOutput = Pipe()
    private let standardError = Pipe()
    private let lock = NSLock()
    private var output = Data()
    private var errorOutput = Data()
    private var outputEnded = false
    private var errorEnded = false
    private var terminated = false
    private var finished = false
    private var continuation: CheckedContinuation<AntigravityCommandResult, Error>?
    private var timeoutTask: Task<Void, Never>?

    init(executable: URL, arguments: [String], maximumStandardOutputBytes: Int, maximumStandardErrorBytes: Int) {
        self.executable = executable
        self.arguments = arguments
        self.maximumStandardOutputBytes = maximumStandardOutputBytes
        self.maximumStandardErrorBytes = maximumStandardErrorBytes
    }

    func start(timeout: TimeInterval) async throws -> AntigravityCommandResult {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
            configure()
            do {
                try process.run()
            } catch {
                finish(.failure(AntigravityCommandError.couldNotStart))
                return
            }
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(timeout))
                self?.timeOut()
            }
        }
    }

    func cancel() {
        finish(.failure(AntigravityCommandError.cancelled))
    }

    private func configure() {
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in ProcessAntigravityCommandRunner.environmentOverrides { environment[key] = value }
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput
        process.standardError = standardError
        standardOutput.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.read(handle.availableData, isStandardOutput: true)
        }
        standardError.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.read(handle.availableData, isStandardOutput: false)
        }
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            lock.lock()
            terminated = true
            lock.unlock()
            finishIfComplete()
        }
    }

    /// An empty read is the writer closing the pipe: the stream is done.
    private func read(_ data: Data, isStandardOutput: Bool) {
        lock.lock()
        if isStandardOutput {
            output.append(data)
            outputEnded = outputEnded || data.isEmpty
        } else {
            errorOutput.append(data)
            errorEnded = errorEnded || data.isEmpty
        }
        let overflow = output.count > maximumStandardOutputBytes || errorOutput.count > maximumStandardErrorBytes
        lock.unlock()
        if overflow {
            finish(.failure(AntigravityCommandError.outputTooLarge))
        } else {
            finishIfComplete()
        }
    }

    private func finishIfComplete() {
        lock.lock()
        // `terminationStatus` raises while the task is still running, so it is read only once the task
        // itself reported that it ended.
        let result = terminated && outputEnded && errorEnded ? AntigravityCommandResult(
            exitCode: process.terminationStatus,
            standardOutput: output,
            standardError: errorOutput
        ) : nil
        lock.unlock()
        guard let result else { return }
        finish(.success(result))
    }

    private func timeOut() {
        finish(.failure(AntigravityCommandError.timedOut))
    }

    /// The one place a run ends. Whoever gets here first wins: the normal exit, the time limit, the output
    /// cap, or cancellation.
    private func finish(_ result: Result<AntigravityCommandResult, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        timeoutTask?.cancel()
        timeoutTask = nil
        standardOutput.fileHandleForReading.readabilityHandler = nil
        standardError.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil
        stop()
        continuation?.resume(with: result)
    }

    /// A run that ended early still has to take its child with it, and a child that ignores the polite
    /// signal is killed. The task is held until it has really exited: releasing a running `Process`
    /// raises.
    private func stop() {
        guard process.isRunning else { return }
        process.terminate()
        let process = self.process
        Task {
            try? await Task.sleep(for: .seconds(ProcessAntigravityCommandRunner.killGrace))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            for _ in 0..<100 where process.isRunning {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}
