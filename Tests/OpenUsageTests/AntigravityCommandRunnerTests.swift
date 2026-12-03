import XCTest
@testable import OpenUsage

/// The real child process: bounded time, bounded output, cancellation, and one run at a time.
final class AntigravityCommandRunnerTests: XCTestCase {
    private static let shell = URL(fileURLWithPath: "/bin/sh")

    private func runner(
        maximumStandardOutputBytes: Int = ProcessAntigravityCommandRunner.defaultMaximumStandardOutputBytes,
        maximumStandardErrorBytes: Int = ProcessAntigravityCommandRunner.defaultMaximumStandardErrorBytes
    ) -> ProcessAntigravityCommandRunner {
        ProcessAntigravityCommandRunner(
            executable: Self.shell,
            maximumStandardOutputBytes: maximumStandardOutputBytes,
            maximumStandardErrorBytes: maximumStandardErrorBytes
        )
    }

    func testARunAnswersWithItsExitCodeAndBothStreams() async throws {
        let result = try await runner().run(["-c", "printf out; printf err >&2; exit 3"], timeout: 10)

        XCTAssertEqual(result.exitCode, 3)
        XCTAssertEqual(String(decoding: result.standardOutput, as: UTF8.self), "out")
        XCTAssertEqual(String(decoding: result.standardError, as: UTF8.self), "err")
    }

    /// The child gets its arguments, and no terminal: a read of stdin ends at once instead of hanging.
    func testTheChildGetsItsArgumentsAndNoTerminal() async throws {
        let result = try await runner().run(["-c", "printf '%s' \"$1\"; cat", "sh", "usage --json"], timeout: 10)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(String(decoding: result.standardOutput, as: UTF8.self), "usage --json")
    }

    func testACommandThatOutlivesItsLimitIsKilled() async {
        do {
            _ = try await runner().run(["-c", "exec sleep 30"], timeout: 0.3)
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? AntigravityCommandError, .timedOut)
        }
    }

    func testACommandThatWritesTooMuchIsKilled() async {
        do {
            _ = try await runner(maximumStandardOutputBytes: 4096).run(["-c", "exec yes"], timeout: 30)
            XCTFail("expected the output cap to end the run")
        } catch {
            XCTAssertEqual(error as? AntigravityCommandError, .outputTooLarge)
        }
    }

    func testACancelledReadKillsItsCommand() async {
        let command = runner()
        let task = Task { try await command.run(["-c", "exec sleep 30"], timeout: 30) }
        try? await Task.sleep(for: .milliseconds(300))
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("expected the cancellation to end the run")
        } catch {
            XCTAssertEqual(error as? AntigravityCommandError, .cancelled)
        }
    }

    func testACommandThatCannotStartFails() async {
        do {
            _ = try await ProcessAntigravityCommandRunner(executable: URL(fileURLWithPath: "/nonexistent/agy"))
                .run(["usage", "--json"], timeout: 10)
            XCTFail("expected the run to fail")
        } catch {
            XCTAssertEqual(error as? AntigravityCommandError, .couldNotStart)
        }
    }

    /// A second read waits for the first instead of starting a second process.
    func testOnlyOneRunHappensAtATime() async throws {
        let tracker = RunTracker()
        let gate = AntigravityRunGate()

        let results = try await withThrowingTaskGroup(of: Int32.self) { group in
            for _ in 0..<3 {
                group.addTask { try await gate.run { try await tracker.run() }.exitCode }
            }
            var collected: [Int32] = []
            for try await result in group { collected.append(result) }
            return collected
        }

        XCTAssertEqual(results, [0, 0, 0])
        let maximum = await tracker.maximumConcurrent
        XCTAssertEqual(maximum, 1, "two reads must never overlap")
    }
}

private actor RunTracker {
    private var current = 0
    private(set) var maximumConcurrent = 0

    func run() async throws -> AntigravityCommandResult {
        current += 1
        maximumConcurrent = max(maximumConcurrent, current)
        try await Task.sleep(for: .milliseconds(80))
        current -= 1
        return AntigravityCommandResult(exitCode: 0, standardOutput: Data(), standardError: Data())
    }
}
