import XCTest
@testable import ClaudeWatch

final class ClaudeVersionTests: XCTestCase {
    private var home: URL!

    override func setUp() {
        home = FileManager.default.temporaryDirectory.appending(path: "cw-version-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    func testComparesNumerically() throws {
        XCTAssertLessThan(try XCTUnwrap(ClaudeVersion("2.1.99")), .interruptHook)
        XCTAssertGreaterThan(try XCTUnwrap(ClaudeVersion("2.10.0")), .interruptHook)
        XCTAssertNil(ClaudeVersion("2.1"))
        XCTAssertNil(ClaudeVersion("2.1.x"))
    }

    func testFindsTheOldestInstall() throws {
        XCTAssertNil(oldest(), "nothing installed")

        let native = try add(".local/share/claude/versions/2.1.340")
        try link(".local/bin/claude", to: native)
        XCTAssertEqual(oldest()?.description, "2.1.340")

        // An old extension folder left behind does not count, the newest does.
        try add(".vscode/extensions/anthropic.claude-code-2.1.100-darwin-arm64/package.json")
        try add(".vscode/extensions/anthropic.claude-code-2.1.358-darwin-arm64/package.json")
        XCTAssertEqual(oldest()?.description, "2.1.340")

        // npm keeps the version in package.json.
        let package = "lib/node_modules/@anthropic-ai/claude-code"
        try add("\(package)/package.json", #"{"name":"@anthropic-ai/claude-code","version":"2.1.320"}"#)
        let npm = try add("\(package)/cli.js")
        try link(".npm-global/bin/claude", to: npm)
        XCTAssertEqual(oldest()?.description, "2.1.320")

        // One that cannot be identified means none can be assumed.
        try link(".bun/bin/claude", to: add("somewhere/claude"))
        XCTAssertNil(oldest())
    }

    private func oldest() -> ClaudeVersion? { ClaudeVersion.oldestInstalled(home: home, system: []) }

    @discardableResult
    private func add(_ path: String, _ text: String = "") throws -> URL {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func link(_ path: String, to target: URL) throws {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
    }
}
