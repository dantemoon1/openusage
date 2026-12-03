import Foundation

/// A dotted version from `agy --version`, which prints a bare version such as `1.5.23`.
struct AntigravityVersion: Comparable, Equatable, Sendable {
    var major: Int
    var minor: Int
    var patch: Int

    init(_ major: Int, _ minor: Int, _ patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// The first dotted number in `text`, with or without a patch component. `nil` when there is none.
    init?(parsing text: String) {
        guard let match = text.firstMatch(of: /(\d+)\.(\d+)(?:\.(\d+))?/) else { return nil }
        let (_, major, minor, patch) = match.output
        guard let major = Int(major), let minor = Int(minor) else { return nil }
        self.init(major, minor, patch.map { Int($0) ?? 0 } ?? 0)
    }

    static func < (lhs: AntigravityVersion, rhs: AntigravityVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}
