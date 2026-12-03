import XCTest
@testable import OpenUsage

/// `agy usage --json` as the official CLI prints it, mapped to the account's four rows.
final class AntigravityUsageMapperTests: XCTestCase {
    private static func bucket(
        _ id: String, window: String? = nil, fraction: String? = nil, reset: String? = nil, disabled: Bool? = nil
    ) -> String {
        var fields = ["\"id\":\"\(id)\""]
        if let window { fields.append("\"window\":\"\(window)\"") }
        if let fraction { fields.append("\"remaining_fraction\":\(fraction)") }
        if let reset { fields.append("\"reset_time\":\"\(reset)\"") }
        if let disabled { fields.append("\"disabled\":\(disabled)") }
        return "{\(fields.joined(separator: ","))}"
    }

    private static func payload(groups: String) -> String {
        "{\"conversation_id\":\"\",\"status\":\"SUCCESS\",\"response\":\"\",\"command\":{\"name\":\"usage\",\"data\":{\"groups\":[\(groups)]}}}"
    }

    private static let active = payload(groups: """
    {"name":"Gemini Models","buckets":[\(bucket("gemini-weekly", window: "weekly", fraction: "0.6318593621253967", reset: "2026-12-09T01:15:44Z")),\(bucket("gemini-5h", window: "5h", fraction: "0.5990053415298462", reset: "2026-12-04T03:04:25Z"))]},
    {"name":"Claude and GPT models","buckets":[\(bucket("3p-weekly", window: "weekly", fraction: "1", reset: "1970-01-01T00:00:00Z")),\(bucket("3p-5h", window: "5h", fraction: "1", reset: "1970-01-01T00:00:00Z"))]}
    """)

    private func progress(_ line: MetricLine?) -> (used: Double, resetsAt: Date?)? {
        guard case .progress(_, let used, _, _, let resetsAt, _)? = line else { return nil }
        return (used, resetsAt)
    }

    private func labels(_ usage: ProviderUsage) -> [String] { usage.lines.map { $0.label } }

    func testTheFourWindowsBecomeFourRowsInTheCardOrder() throws {
        let usage = try AntigravityUsageMapper.map(Data(Self.active.utf8))

        XCTAssertNil(usage.plan)
        XCTAssertEqual(labels(usage), [
            AntigravityMetric.sessionLabel, AntigravityMetric.weeklyLabel,
            AntigravityMetric.claudeLabel, AntigravityMetric.claudeWeeklyLabel
        ])
        let session = try XCTUnwrap(progress(usage.lines.first { $0.label == AntigravityMetric.sessionLabel }))
        XCTAssertEqual(session.used, 40.0994658, accuracy: 0.0001)
        XCTAssertEqual(session.resetsAt, OpenUsageISO8601.date(from: "2026-12-04T03:04:25Z"))
        let weekly = try XCTUnwrap(progress(usage.lines.first { $0.label == AntigravityMetric.weeklyLabel }))
        XCTAssertEqual(weekly.used, 36.8140637, accuracy: 0.0001)
        XCTAssertEqual(weekly.resetsAt, OpenUsageISO8601.date(from: "2026-12-09T01:15:44Z"))
    }

    func testAnUntouchedWindowReportsNoResetDateAndNoUsage() throws {
        let usage = try AntigravityUsageMapper.map(Data(Self.active.utf8))

        for label in [AntigravityMetric.claudeLabel, AntigravityMetric.claudeWeeklyLabel] {
            let row = try XCTUnwrap(progress(usage.lines.first { $0.label == label }))
            XCTAssertEqual(row.used, 0, accuracy: 0.0001)
            XCTAssertNil(row.resetsAt, "the Unix epoch means the window has not started")
        }
    }

    func testAnExhaustedWindowReadsAsFullyUsed() throws {
        let json = Self.payload(groups: "{\"name\":\"Gemini Models\",\"buckets\":[\(Self.bucket("gemini-5h", window: "5h", fraction: "0", reset: "2026-12-04T03:04:25Z"))]}")

        let usage = try AntigravityUsageMapper.map(Data(json.utf8))

        let session = try XCTUnwrap(progress(usage.lines.first))
        XCTAssertEqual(session.used, 100, accuracy: 0.0001)
        XCTAssertEqual(session.resetsAt, OpenUsageISO8601.date(from: "2026-12-04T03:04:25Z"))
    }

    func testADisabledWindowHasNoRow() throws {
        let json = Self.payload(groups: """
        {"name":"Gemini Models","buckets":[\(Self.bucket("gemini-5h", window: "5h", fraction: "0.5", reset: "2026-12-04T03:04:25Z", disabled: true)),\(Self.bucket("gemini-weekly", window: "weekly", fraction: "0.25", reset: "2026-12-09T01:15:44Z"))]}
        """)

        let usage = try AntigravityUsageMapper.map(Data(json.utf8))

        XCTAssertEqual(labels(usage), [AntigravityMetric.weeklyLabel])
    }

    func testAnUnknownBucketAnUnusableFractionAndAMismatchedWindowAreLeftOut() throws {
        let json = Self.payload(groups: """
        {"name":"Gemini Models","buckets":[
          \(Self.bucket("gemini-argon-wtu-weekly", window: "weekly", fraction: "0.5", reset: "2026-12-09T01:15:44Z")),
          \(Self.bucket("gemini-5h", window: "weekly", fraction: "0.5", reset: "2026-12-04T03:04:25Z")),
          \(Self.bucket("gemini-weekly", window: "weekly")),
          \(Self.bucket("3p-5h", window: "5h", fraction: "0.5", reset: "2026-12-04T03:04:25Z"))]}
        """)

        let usage = try AntigravityUsageMapper.map(Data(json.utf8))

        XCTAssertEqual(labels(usage), [AntigravityMetric.claudeLabel], "only the one usable row survives")
    }

    func testAFieldOfAnUnexpectedTypeDoesNotLoseTheWholeReading() throws {
        let json = Self.payload(groups: """
        {"name":"Gemini Models","buckets":[
          {"id":"gemini-5h","window":"5h","remaining_fraction":"0.5","reset_time":123},
          \(Self.bucket("gemini-weekly", window: "weekly", fraction: "0.25", reset: "2026-12-09T01:15:44Z"))]}
        """)

        let usage = try AntigravityUsageMapper.map(Data(json.utf8))

        XCTAssertEqual(labels(usage), [AntigravityMetric.weeklyLabel])
    }

    func testOutputThatIsNotAUsageReadingIsAnInvalidResponse() {
        for body in ["", "not json", #"{"status":"ERROR"}"#, #"{"status":"SUCCESS"}"#,
                     #"{"status":"SUCCESS","command":{"name":"models","data":{"groups":[]}}}"#] {
            XCTAssertThrowsError(try AntigravityUsageMapper.map(Data(body.utf8)), body) { error in
                XCTAssertEqual(error as? ProviderError, .invalidResponse, body)
            }
        }
    }

    func testASuccessfulReadingWithNoUsableWindowIsUnavailable() {
        let json = Self.payload(groups: "{\"name\":\"Gemini Models\",\"buckets\":[]}")

        XCTAssertThrowsError(try AntigravityUsageMapper.map(Data(json.utf8))) { error in
            XCTAssertEqual(error as? ProviderError, .unavailable(AntigravityUsageMapper.unusableMessage))
        }
    }
}
