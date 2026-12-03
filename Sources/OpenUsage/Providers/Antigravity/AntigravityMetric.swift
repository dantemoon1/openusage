import Foundation

/// The row labels of an Antigravity account. A snapshot line is matched to its descriptor by label, so
/// these and the descriptors' `metricLabel`s must stay identical.
enum AntigravityMetric {
    static let sessionLabel = "Session"
    static let weeklyLabel = "Weekly"
    static let claudeLabel = "Claude"
    static let claudeWeeklyLabel = "Claude Weekly"
}
