import XCTest
import os
@testable import OpenUsage

/// The client's job: run `agy usage --json` once, and turn every way that can fail into a message the
/// account's page can show. Nothing the CLI wrote may reach a message or a log.
final class AntigravityUsageClientTests: XCTestCase {
    private static let reading = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
    {"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h","remaining_fraction":0.5,"reset_time":"2026-12-04T03:04:25Z"}]}
    ]}}}
    """

    private static func client(_ runner: StubAntigravityRunner, locate: URL? = URL(fileURLWithPath: "/opt/homebrew/bin/agy")) -> AntigravityUsageClient {
        AntigravityUsageClient(locate: { locate }, makeRunner: { _ in runner })
    }

    func testOneReadOfTheOfficialSubcommandBecomesTheAccountRows() async throws {
        let runner = StubAntigravityRunner([.success(.init(exitCode: 0, standardOutput: Data(Self.reading.utf8), standardError: Data()))])

        let usage = try await Self.client(runner).read()

        XCTAssertEqual(runner.calls, [["usage", "--json"]], "the read runs the CLI once, with the documented arguments")
        XCTAssertEqual(usage.lines.map(\.label), [AntigravityMetric.sessionLabel])
    }

    func testAMissingCLISaysSo() async {
        let runner = StubAntigravityRunner([])

        do {
            _ = try await Self.client(runner, locate: nil).read()
            XCTFail("expected a missing CLI")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageClient.notFoundMessage))
            XCTAssertTrue(runner.calls.isEmpty)
        }
    }

    func testASignedOutCLIAsksForASignInAndIsNotAskedItsVersion() async {
        let runner = StubAntigravityRunner([.success(.init(
            exitCode: 1, standardOutput: Data(),
            standardError: Data("Error: Please sign in to view account usage. Launch the CLI without arguments to sign in.\n".utf8)
        ))])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected a sign-in message")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageClient.signInMessage))
            XCTAssertEqual(runner.calls, [["usage", "--json"]])
        }
    }

    func testACommandWithoutTheSubcommandAsksForAnUpdate() async {
        let runner = StubAntigravityRunner([.success(.init(
            exitCode: 1, standardOutput: Data(),
            standardError: Data("Error: unexpected argument \"usage\".\n".utf8)
        ))])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected an update message")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageClient.outdatedMessage))
            XCTAssertEqual(runner.calls, [["usage", "--json"]])
        }
    }

    func testAnOlderCLIThatFailsAnotherWayAsksForAnUpdate() async {
        let runner = StubAntigravityRunner([
            .success(.init(exitCode: 1, standardOutput: Data(), standardError: Data("boom".utf8))),
            .success(.init(exitCode: 0, standardOutput: Data("1.5.14\n".utf8), standardError: Data()))
        ])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected an update message")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageClient.outdatedMessage))
            XCTAssertEqual(runner.calls, [["usage", "--json"], ["--version"]])
        }
    }

    func testACurrentCLIThatFailsAnotherWayIsJustAFailedRead() async {
        let runner = StubAntigravityRunner([
            .success(.init(exitCode: 1, standardOutput: Data(), standardError: Data("boom".utf8))),
            .success(.init(exitCode: 0, standardOutput: Data("1.5.23\n".utf8), standardError: Data()))
        ])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected a failed read")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageClient.failedMessage))
        }
    }

    func testOutputThisBuildCannotReadOnAnOlderCLIAsksForAnUpdate() async {
        let runner = StubAntigravityRunner([
            .success(.init(exitCode: 0, standardOutput: Data("{}".utf8), standardError: Data())),
            .success(.init(exitCode: 0, standardOutput: Data("1.5.0".utf8), standardError: Data()))
        ])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected an update message")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageClient.outdatedMessage))
        }
    }

    func testOutputThisBuildCannotReadOnACurrentCLIIsAnInvalidResponse() async {
        let runner = StubAntigravityRunner([
            .success(.init(exitCode: 0, standardOutput: Data("{}".utf8), standardError: Data())),
            .success(.init(exitCode: 0, standardOutput: Data("1.5.23".utf8), standardError: Data()))
        ])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected an invalid response")
        } catch {
            XCTAssertEqual(error as? ProviderError, .invalidResponse)
        }
    }

    func testARunThatOutlivesItsLimitSaysSo() async {
        let runner = StubAntigravityRunner([.failure(AntigravityCommandError.timedOut)])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected a timeout message")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageClient.timedOutMessage))
        }
    }

    func testACancelledReadStaysCancelled() async {
        let runner = StubAntigravityRunner([.failure(AntigravityCommandError.cancelled)])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    /// The CLI's own output can name an account or carry a token-shaped string. Neither may reach the user.
    func testNoMessageCarriesWhatTheCLIPrinted() async {
        let runner = StubAntigravityRunner([
            .success(.init(exitCode: 1, standardOutput: Data("secret-stdout-value".utf8),
                           standardError: Data("Error: refresh_token=secret-stderr-value".utf8))),
            .success(.init(exitCode: 0, standardOutput: Data("1.5.23".utf8), standardError: Data()))
        ])

        do {
            _ = try await Self.client(runner).read()
            XCTFail("expected a failed read")
        } catch {
            let message = (error as? ProviderError)?.localizedDescription ?? ""
            XCTAssertFalse(message.contains("secret-stdout-value"))
            XCTAssertFalse(message.contains("secret-stderr-value"))
            XCTAssertFalse(message.contains("refresh_token"))
        }
    }
}

/// Answers each run from a queue and remembers the arguments it was asked with.
final class StubAntigravityRunner: AntigravityCommandRunner, @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (calls: [[String]](), results: [Result<AntigravityCommandResult, Error>]()))

    init(_ results: [Result<AntigravityCommandResult, Error>]) {
        state.withLock { $0.results = results }
    }

    var calls: [[String]] { state.withLock { $0.calls } }

    func run(_ arguments: [String], timeout: TimeInterval) async throws -> AntigravityCommandResult {
        let result = state.withLock { state -> Result<AntigravityCommandResult, Error> in
            state.calls.append(arguments)
            guard !state.results.isEmpty else { return .failure(AntigravityCommandError.couldNotStart) }
            return state.results.count > 1 ? state.results.removeFirst() : state.results[0]
        }
        return try result.get()
    }
}
