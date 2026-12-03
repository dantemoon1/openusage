import XCTest
@testable import OpenUsage

/// A macOS GUI app's PATH holds only the system directories, so the places `agy` is installed have to be
/// checked directly.
final class AntigravityCLILocatorTests: XCTestCase {
    func testTheUsualInstallLocationsComeBeforePath() {
        let paths = AntigravityCLILocator.candidatePaths(home: "/Users/dante", path: "/usr/bin:/bin")

        XCTAssertEqual(Array(paths.prefix(3)), [
            "/Users/dante/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"
        ])
        XCTAssertTrue(paths.contains("/usr/bin/agy"))
    }

    func testADuplicateDirectoryIsCheckedOnce() {
        let paths = AntigravityCLILocator.candidatePaths(home: "/Users/dante", path: "/usr/local/bin:/usr/local/bin")

        XCTAssertEqual(paths.filter { $0 == "/usr/local/bin/agy" }.count, 1)
    }

    func testOnlyAnExecutableIsFound() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let notExecutable = directory.appendingPathComponent("agy")
        try Data().write(to: notExecutable)

        XCTAssertNil(AntigravityCLILocator.locate(home: directory.path, path: directory.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notExecutable.path)

        XCTAssertEqual(AntigravityCLILocator.locate(home: directory.path, path: directory.path), notExecutable)
    }
}
