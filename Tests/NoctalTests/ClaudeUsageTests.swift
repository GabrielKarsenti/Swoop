import XCTest

/// The status line for Claude Code, run the way Claude Code runs it, in a home folder of its own.
final class ClaudeUsageTests: XCTestCase {
    private var home: URL!
    private var tool: URL { Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ClaudeUsage") }
    private var settings: URL { home.appendingPathComponent(".claude/settings.json") }
    private var reading: URL { home.appendingPathComponent("Library/Application Support/Insomnia/ClaudeUsage.json") }

    override func setUpWithError() throws {
        guard FileManager.default.isExecutableFile(atPath: tool.path) else { throw XCTSkip("ClaudeUsage isn’t built") }
        home = FileManager.default.temporaryDirectory.appendingPathComponent("claude-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    }
    override func tearDown() { if let home { try? FileManager.default.removeItem(at: home) } }

    @discardableResult
    private func run(_ arguments: [String] = [], _ input: String = "") throws -> String {
        let (process, words, said) = (Process(), Pipe(), Pipe())
        (process.executableURL, process.arguments) = (tool, arguments)
        process.environment = ["CFFIXED_USER_HOME": home.path, "HOME": home.path]
        (process.standardInput, process.standardOutput, process.standardError) = (words, said, said)
        try process.run()
        try words.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try words.fileHandleForWriting.close()
        let answer = said.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: answer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func line() throws -> [String: String]? {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])["statusLine"] as? [String: String]
    }

    func testItWritesOnlyTheTwoLimits() throws {
        let now = Date().timeIntervalSince1970
        let input = """
            {"session_id":"secret","cwd":"/private/place","rate_limits":{"five_hour":{"used_percentage":25.4,"resets_at":\(now + 3600)},
            "seven_day":{"used_percentage":60,"resets_at":\(now + 86_400)}}}
            """
        XCTAssertEqual(try run([], input), "Claude remaining · 40% weekly · 75% 5h")
        let saved = try String(contentsOf: reading, encoding: .utf8)
        XCTAssertFalse(saved.contains("secret") || saved.contains("private"))
        XCTAssertTrue(saved.contains("\"five_hour\"") && saved.contains("\"seven_day\""))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: reading.path)[.posixPermissions] as? Int, 0o600)
    }

    func testWhatIsOverOrMissingIsLeftOut() throws {
        let now = Date().timeIntervalSince1970
        XCTAssertEqual(try run([], "{}"), "")
        XCTAssertEqual(try run([], "nonsense"), "")
        XCTAssertEqual(try run([], "{\"rate_limits\":{\"five_hour\":{\"used_percentage\":25,\"resets_at\":\(now - 5)}}}"), "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: reading.path))
    }

    func testTheOldAppsLineIsTakenOver() throws {
        let old = #"{"model":"x","statusLine":{"type":"command","command":"\"$HOME/Applications/Noctal.app/Contents/Helpers/insomnia-usage\""}}"#
        try old.write(to: settings, atomically: true, encoding: .utf8)
        XCTAssertTrue(try run(["--status"]).contains("old Noctal app"))
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), old)
        try run(["--enable"])
        XCTAssertEqual(try line(), ["type": "command", "command": #""$HOME/Applications/Swoop.app/Contents/MacOS/ClaudeUsage""#])
        XCTAssertTrue(try String(contentsOf: settings, encoding: .utf8).contains("\"model\" : \"x\""))
        XCTAssertEqual(try run(["--status"]), "Claude Code readings are enabled.")
        try run(["--disable"])
        XCTAssertNil(try line())
    }

    func testAnotherStatusLineStays() throws {
        let other = #"{"statusLine":{"type":"command","command":"mine"}}"#
        try other.write(to: settings, atomically: true, encoding: .utf8)
        XCTAssertTrue(try run(["--enable"]).contains("unchanged"))
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), other)
    }
}
