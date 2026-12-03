import XCTest
import os
@testable import OpenUsage

/// An Antigravity account end to end: it reads only through the official CLI, and only once the user has
/// connected it to that CLI.
@MainActor
final class AntigravityProviderTests: XCTestCase {
    private static let usage = ProviderUsage(plan: nil, lines: [
        .percent(AntigravityMetric.sessionLabel, 40, resetsAt: Date(timeIntervalSince1970: 1_793_790_000), periodMs: MetricPeriod.sessionMs),
        .percent(AntigravityMetric.weeklyLabel, 36.8, resetsAt: Date(timeIntervalSince1970: 1_793_979_000), periodMs: MetricPeriod.weekMs),
        .percent(AntigravityMetric.claudeLabel, 0, periodMs: MetricPeriod.sessionMs),
        .percent(AntigravityMetric.claudeWeeklyLabel, 0, periodMs: MetricPeriod.weekMs)
    ])

    private func runtime(
        credential: AccountCredential?,
        reading: StubAntigravityUsage? = nil
    ) throws -> (AccountProviderRuntime, InMemoryCredentialVault, Account) {
        let account = Account(kind: .antigravity, label: "dante142@gmail.com")
        let vault = InMemoryCredentialVault()
        if let credential { try vault.save(credential, for: account.id) }
        let runtime = AccountProviderRuntime(
            account: account, vault: vault,
            antigravity: reading ?? StubAntigravityUsage(.success(AntigravityProviderTests.usage))
        )
        return (runtime, vault, account)
    }

    /// The account a build with the removed sign-in flow left behind: a stored Google sign-in OpenUsage
    /// must not use, and must not guess is the CLI's account.
    func testAStoredSignInFromTheRemovedFlowAsksForAReconnectionAndIsNeverRead() async throws {
        let (runtime, _, _) = try runtime(
            credential: .oauth(OAuthTokens(accessToken: "google-access", refreshToken: "google-refresh"))
        )

        let result = await runtime.refresh()

        guard case .failure(let failure) = result else { return XCTFail("expected a failure") }
        XCTAssertEqual(failure.message, AccountProviderRuntime.antigravityReconnectNeeded.localizedDescription)
        XCTAssertEqual(failure.kind, .refused)
    }

    func testAnAccountWithNoStoredItemAsksForAReconnection() async throws {
        let (runtime, _, _) = try runtime(credential: nil)

        let result = await runtime.refresh()

        guard case .failure(let failure) = result else { return XCTFail("expected a failure") }
        XCTAssertEqual(failure.message, AccountProviderRuntime.antigravityReconnectNeeded.localizedDescription)
    }

    func testAConnectedAccountReadsThroughTheCLI() async throws {
        let reading = StubAntigravityUsage(.success(Self.usage))
        let (runtime, _, _) = try runtime(credential: .cli, reading: reading)

        let snapshot = try await runtime.refresh().get()

        XCTAssertEqual(reading.calls, 1)
        XCTAssertNil(snapshot.plan)
        XCTAssertEqual(snapshot.lines, Self.usage.lines)
    }

    func testEveryRowFindsItsDescriptor() async throws {
        let (runtime, _, _) = try runtime(credential: .cli)

        let snapshot = try await runtime.refresh().get()

        for descriptor in runtime.widgetDescriptors {
            XCTAssertNotNil(snapshot.line(label: descriptor.metricLabel), "\(descriptor.key) has no row")
        }
    }

    func testTheCardShowsTheFourQuotaWindowsInTheSavedOrder() throws {
        let (runtime, _, _) = try runtime(credential: .cli)

        XCTAssertEqual(runtime.widgetDescriptors.map(\.key), ["geminiPro", "geminiWeekly", "claude", "claudeWeekly"])
        XCTAssertEqual(runtime.widgetDescriptors.map(\.title), ["Gemini 5h", "Gemini", "Claude 5h", "Claude"])
        XCTAssertEqual(runtime.widgetDescriptors.map(\.metricLabel), [
            AntigravityMetric.sessionLabel, AntigravityMetric.weeklyLabel,
            AntigravityMetric.claudeLabel, AntigravityMetric.claudeWeeklyLabel
        ])
        XCTAssertEqual(runtime.widgetDescriptors.flatMap { $0.limitResources.map(\.key) },
                       ["geminiSession", "geminiWeekly", "nonGeminiSession", "nonGeminiWeekly"])
    }

    /// A reconnection proves itself the way every other sign-in does: the new credential reads usage
    /// before it replaces the stored one.
    func testAReconnectionProvesItselfWithOneRead() async throws {
        let reading = StubAntigravityUsage(.success(Self.usage))
        let (runtime, _, _) = try runtime(credential: .cli, reading: reading)

        let snapshot = try await runtime.readSnapshot(using: .cli)

        XCTAssertEqual(reading.calls, 1)
        XCTAssertEqual(snapshot.lines, Self.usage.lines)
    }

    func testAFailingCLIReadSurfacesItsOwnMessage() async throws {
        let reading = StubAntigravityUsage(.failure(ProviderError.unavailable(AntigravityUsageClient.signInMessage)))
        let (runtime, _, _) = try runtime(credential: .cli, reading: reading)

        let result = await runtime.refresh()

        guard case .failure(let failure) = result else { return XCTFail("expected a failure") }
        XCTAssertEqual(failure.message, AntigravityUsageClient.signInMessage)
        XCTAssertEqual(failure.kind, .refused, "a CLI failure must not look like a network outage")
    }
}

/// Answers the account's read and counts how often it was asked.
final class StubAntigravityUsage: AntigravityUsageReading, @unchecked Sendable {
    private struct State {
        var calls = 0
        var result: Result<ProviderUsage, Error>
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ result: Result<ProviderUsage, Error>) {
        state = OSAllocatedUnfairLock(initialState: State(result: result))
    }

    var calls: Int { state.withLock { $0.calls } }

    func read() async throws -> ProviderUsage {
        let result = state.withLock { state -> Result<ProviderUsage, Error> in
            state.calls += 1
            return state.result
        }
        return try result.get()
    }
}
