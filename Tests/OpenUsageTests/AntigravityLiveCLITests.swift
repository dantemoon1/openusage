import XCTest
@testable import OpenUsage

/// Reads the Antigravity CLI installed on this Mac, if there is one. It never fails a machine without
/// the CLI, or one that is signed out: those runs skip.
final class AntigravityLiveCLITests: XCTestCase {
    func testTheInstalledCLIAnswersAReadingThisBuildCanMap() async throws {
        guard let executable = AntigravityCLILocator.locate() else {
            throw XCTSkip("no Antigravity CLI on this Mac")
        }
        let client = AntigravityUsageClient()

        let version = AntigravityVersion(parsing: try await Self.version(of: executable))
        try XCTSkipUnless(version != nil, "the CLI printed no version")
        XCTAssertGreaterThanOrEqual(version!, AntigravityUsageClient.minimumVersion, "agy usage needs 1.5.22 or newer")

        let usage: ProviderUsage
        do {
            usage = try await client.read()
        } catch ProviderError.unavailable(let message) where message == AntigravityUsageClient.signInMessage {
            throw XCTSkip("the installed CLI is not signed in")
        }

        XCTAssertFalse(usage.lines.isEmpty)
        let known: Set<String> = [
            AntigravityMetric.sessionLabel, AntigravityMetric.weeklyLabel,
            AntigravityMetric.claudeLabel, AntigravityMetric.claudeWeeklyLabel
        ]
        for line in usage.lines {
            XCTAssertTrue(known.contains(line.label), "unexpected row \(line.label)")
            guard case .progress(_, let used, _, _, _, _) = line else { return XCTFail("not a percentage row") }
            XCTAssertGreaterThanOrEqual(used, 0)
            XCTAssertLessThanOrEqual(used, 100)
        }
        let descriptors = await AccountProviderRuntime.widgetDescriptors(for: Account(kind: .antigravity, label: "Live"))
        for descriptor in descriptors {
            XCTAssertNotNil(usage.lines.first { $0.label == descriptor.metricLabel },
                            "\(descriptor.key) has no row in the live reading")
        }
    }

    private static func version(of executable: URL) async throws -> String {
        let result = try await ProcessAntigravityCommandRunner(executable: executable).run(["--version"], timeout: 30)
        return String(decoding: result.standardOutput, as: UTF8.self)
    }
}
