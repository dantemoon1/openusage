import Foundation

/// Reads an Antigravity account's quota. The official CLI owns the sign-in and the network calls; this
/// only runs `agy usage --json` and maps what it prints.
protocol AntigravityUsageReading: Sendable {
    func read() async throws -> ProviderUsage
}

struct AntigravityUsageClient: AntigravityUsageReading {
    /// The first CLI release with the read-only `agy usage` subcommand.
    static let minimumVersion = AntigravityVersion(1, 5, 22)
    /// Well inside the store's per-account refresh deadline, so a hung CLI fails its own read.
    static let timeout: TimeInterval = 30
    static let usageArguments = ["usage", "--json"]
    static let versionArguments = ["--version"]

    static let notFoundMessage = "OpenUsage couldn’t find the Antigravity CLI. Install it, then reconnect this account."
    static let outdatedMessage = "Update the Antigravity CLI to 1.5.22 or newer to see limits."
    static let signInMessage = "Sign in with the Antigravity CLI to see limits. Run agy, sign in, then refresh."
    static let timedOutMessage = "The Antigravity CLI took too long to answer. Try again shortly."
    static let failedMessage = "OpenUsage couldn’t read Antigravity limits. Refresh to try again."

    var locate: @Sendable () -> URL?
    var makeRunner: @Sendable (URL) -> any AntigravityCommandRunner

    init(
        locate: @escaping @Sendable () -> URL? = { AntigravityCLILocator.locate() },
        makeRunner: @escaping @Sendable (URL) -> any AntigravityCommandRunner = { ProcessAntigravityCommandRunner(executable: $0) }
    ) {
        self.locate = locate
        self.makeRunner = makeRunner
    }

    func read() async throws -> ProviderUsage {
        guard let executable = locate() else { throw ProviderError.unavailable(Self.notFoundMessage) }
        let runner = makeRunner(executable)
        let result = try await run(Self.usageArguments, with: runner)
        guard result.exitCode == 0 else { throw await failure(result, runner: runner) }
        do {
            return try AntigravityUsageMapper.map(result.standardOutput)
        } catch {
            throw await mappingFailure(error, runner: runner)
        }
    }

    /// A run that timed out, was cancelled, or could not start becomes an account-level message. Nothing
    /// the CLI wrote is logged.
    private func run(_ arguments: [String], with runner: any AntigravityCommandRunner) async throws -> AntigravityCommandResult {
        do {
            return try await runner.run(arguments, timeout: Self.timeout)
        } catch AntigravityCommandError.timedOut {
            throw ProviderError.unavailable(Self.timedOutMessage)
        } catch AntigravityCommandError.cancelled, is CancellationError {
            throw CancellationError()
        } catch {
            AppLog.warn(LogTag.plugin("antigravity"), "the Antigravity CLI could not be run")
            throw ProviderError.unavailable(Self.failedMessage)
        }
    }

    private func failure(_ result: AntigravityCommandResult, runner: any AntigravityCommandRunner) async -> ProviderError {
        let standardError = String(decoding: result.standardError, as: UTF8.self)
        if standardError.range(of: "please sign in", options: .caseInsensitive) != nil {
            return .unavailable(Self.signInMessage)
        }
        // An older CLI has no `usage` subcommand and says so; a PATH binary has no known version until then.
        if standardError.contains("unexpected argument") {
            return .unavailable(Self.outdatedMessage)
        }
        if await isOutdated(runner) { return .unavailable(Self.outdatedMessage) }
        AppLog.warn(LogTag.plugin("antigravity"), "the CLI's usage read exited \(result.exitCode); its output is not logged")
        return .unavailable(Self.failedMessage)
    }

    private func mappingFailure(_ error: Error, runner: any AntigravityCommandRunner) async -> ProviderError {
        if await isOutdated(runner) { return .unavailable(Self.outdatedMessage) }
        return (error as? ProviderError) ?? .unavailable(Self.failedMessage)
    }

    /// Only asked when a read already failed, so the common path runs the CLI once.
    private func isOutdated(_ runner: any AntigravityCommandRunner) async -> Bool {
        guard let result = try? await runner.run(Self.versionArguments, timeout: Self.timeout), result.exitCode == 0,
              let version = AntigravityVersion(parsing: String(decoding: result.standardOutput, as: UTF8.self))
        else { return false }
        return version < Self.minimumVersion
    }
}
