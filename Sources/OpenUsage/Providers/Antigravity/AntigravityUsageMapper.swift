import Foundation

/// Maps `agy usage --json` to the account's rows. Pure: it reads bytes and returns lines.
enum AntigravityUsageMapper {
    /// The four quota windows the CLI reports, in the order the account's card shows them. Gemini and
    /// Claude/GPT are metered apart, so an exhausted Gemini window leaves the Claude rows alone.
    struct Window: Sendable {
        let bucketID: String
        let label: String
        let window: String
        let periodMs: Int
    }

    static let windows: [Window] = [
        Window(bucketID: "gemini-5h", label: AntigravityMetric.sessionLabel, window: "5h", periodMs: MetricPeriod.sessionMs),
        Window(bucketID: "gemini-weekly", label: AntigravityMetric.weeklyLabel, window: "weekly", periodMs: MetricPeriod.weekMs),
        Window(bucketID: "3p-5h", label: AntigravityMetric.claudeLabel, window: "5h", periodMs: MetricPeriod.sessionMs),
        Window(bucketID: "3p-weekly", label: AntigravityMetric.claudeWeeklyLabel, window: "weekly", periodMs: MetricPeriod.weekMs)
    ]

    static let unusableMessage = "Antigravity did not return usable quota information."

    static func map(_ data: Data) throws -> ProviderUsage {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            AppLog.warn(LogTag.plugin("antigravity"), "the CLI's usage output is not the JSON this build reads")
            throw ProviderError.invalidResponse
        }
        guard envelope.status == "SUCCESS", envelope.command?.name == "usage", let groups = envelope.command?.payload?.groups else {
            AppLog.warn(LogTag.plugin("antigravity"), "the CLI's usage output reports no successful usage command")
            throw ProviderError.invalidResponse
        }

        let buckets = groups.flatMap { $0.buckets ?? [] }
        var lines: [MetricLine] = []
        for window in windows {
            guard let bucket = buckets.first(where: { $0.id == window.bucketID }) else { continue }
            if let reported = bucket.window, reported != window.window {
                AppLog.warn(LogTag.plugin("antigravity"), "bucket '\(window.bucketID)' reports window '\(reported)'; dropping its row")
                continue
            }
            // A disabled window has no quota to report, so the card leaves the row out.
            guard bucket.disabled != true else { continue }
            guard let fraction = bucket.remainingFraction, fraction.isFinite else {
                AppLog.warn(LogTag.plugin("antigravity"), "bucket '\(window.bucketID)' has no usable remaining fraction; dropping its row")
                continue
            }
            lines.append(.percent(
                window.label,
                (1 - max(0, min(1, fraction))) * 100,
                resetsAt: resetDate(bucket.resetTime),
                periodMs: window.periodMs
            ))
        }
        guard !lines.isEmpty else { throw ProviderError.unavailable(unusableMessage) }
        return ProviderUsage(plan: nil, lines: lines)
    }

    /// An untouched window reports the Unix epoch, which means the window has not started: the row shows
    /// no reset date, which is what marks a fresh session.
    private static func resetDate(_ raw: String?) -> Date? {
        guard let raw, let date = OpenUsageISO8601.date(from: raw), date.timeIntervalSince1970 > 1 else { return nil }
        return date
    }
}

private struct Envelope: Decodable {
    let status: String?
    let command: Command?

    struct Command: Decodable {
        let name: String?
        let payload: Payload?

        private enum CodingKeys: String, CodingKey { case name, data }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? nil
            payload = try? container.decodeIfPresent(Payload.self, forKey: .data)
        }
    }

    struct Payload: Decodable {
        let groups: [Group]?
    }

    struct Group: Decodable {
        let buckets: [Bucket]?

        private enum CodingKeys: String, CodingKey { case buckets }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            buckets = try? container.decodeIfPresent([Bucket].self, forKey: .buckets)
        }
    }

    /// Decoded field by field: an unexpected type in one field must not lose the whole reading.
    struct Bucket: Decodable {
        let id: String?
        let window: String?
        let remainingFraction: Double?
        let resetTime: String?
        let disabled: Bool?

        private enum CodingKeys: String, CodingKey {
            case id, window, disabled
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }

        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            id = container.flatMap { (try? $0.decodeIfPresent(String.self, forKey: .id)) ?? nil }
            window = container.flatMap { (try? $0.decodeIfPresent(String.self, forKey: .window)) ?? nil }
            remainingFraction = container.flatMap { (try? $0.decodeIfPresent(Double.self, forKey: .remainingFraction)) ?? nil }
            resetTime = container.flatMap { (try? $0.decodeIfPresent(String.self, forKey: .resetTime)) ?? nil }
            disabled = container.flatMap { (try? $0.decodeIfPresent(Bool.self, forKey: .disabled)) ?? nil }
        }
    }
}
