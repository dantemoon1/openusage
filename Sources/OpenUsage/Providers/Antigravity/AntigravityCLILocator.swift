import Foundation

/// Where `agy` is found. A macOS GUI app's PATH holds only the system directories, so the places the
/// official installer and the usual package managers use are checked directly before PATH.
enum AntigravityCLILocator {
    static func candidatePaths(
        home: String = NSHomeDirectory(),
        path: String = ProcessInfo.processInfo.environment["PATH"] ?? ""
    ) -> [String] {
        var seen = Set<String>()
        let paths = ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
            + path.split(separator: ":").map { "\($0)/agy" }
        return paths.filter { seen.insert($0).inserted }
    }

    static func locate(
        fileManager: FileManager = .default,
        home: String = NSHomeDirectory(),
        path: String = ProcessInfo.processInfo.environment["PATH"] ?? ""
    ) -> URL? {
        candidatePaths(home: home, path: path)
            .first { fileManager.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }
}
