@testable import PulseCore
import XCTest

final class ClaudeActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 10000)
    private let command = "sh '/tmp/x y/claude-activity-hook.sh' || true"

    private func activity(_ word: String, ago: TimeInterval = 1) -> ClaudeActivity {
        ClaudeActivity(word: word, at: now.addingTimeInterval(-ago))
    }

    func testAskingTurnsTheSessionIntoWaiting() {
        let shown = ClaudeActivity.resolve(status: "busy", activity: activity("asking"), now: now)

        XCTAssertEqual(shown.state, "waiting")
        XCTAssertEqual(shown.activity, "asking")
    }

    func testInterruptedSessionDropsWhatItWasDoing() {
        XCTAssertNil(ClaudeActivity.resolve(status: "idle", activity: activity("asking"), now: now).activity)
        XCTAssertEqual(ClaudeActivity.resolve(status: "idle", activity: activity("done"), now: now).activity, "done")
        XCTAssertNil(ClaudeActivity.resolve(status: "busy", activity: activity("done"), now: now).activity)
        XCTAssertNil(
            ClaudeActivity.resolve(status: "busy", activity: activity("testing", ago: 4000), now: now)
                .activity
        )
    }

    func testInstallKeepsTheUsersOwnSettingsAndCanBeUndone() throws {
        let original = Data(
            #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
                .utf8
        )

        let installed = try ClaudeActivityHooks.install(into: original, command: command)
        let twice = try ClaudeActivityHooks.install(into: installed, command: command)
        let removed = try ClaudeActivityHooks.remove(from: twice)

        XCTAssertEqual(installed, twice)
        XCTAssertTrue(try XCTUnwrap(String(data: installed, encoding: .utf8)).contains("PermissionRequest"))
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: removed) as? NSDictionary,
            try JSONSerialization.jsonObject(with: original) as? NSDictionary
        )
    }

    func testUnknownShapeIsLeftAlone() {
        XCTAssertThrowsError(try ClaudeActivityHooks.install(into: Data("[1]".utf8), command: command))
        XCTAssertThrowsError(try ClaudeActivityHooks.install(
            into: Data(#"{"hooks":{"Stop":"x"}}"#.utf8),
            command: command
        ))
        XCTAssertThrowsError(try ClaudeActivityHooks.install(into: Data("{".utf8), command: command))
    }

    func testScriptRecordsOneWordPerSession() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + " spaced")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appending(path: "claude-activity-hook.sh")
        try Data(ClaudeActivityHooks.script.utf8).write(to: script)

        func run(_ json: String) throws -> String? {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = [script.path]
            let input = Pipe()
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            input.fileHandleForWriting.write(Data(json.utf8))
            try input.fileHandleForWriting.close()
            let printed = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            // 钩子有任何输出都可能被 Claude Code 当成指令。
            XCTAssertEqual(printed.count, 0)
            return try? String(contentsOf: folder.appending(path: "claude-activity/s-1"), encoding: .utf8)
        }
        func event(_ name: String, _ tool: String, _ command: String = "ls") -> String {
            #"{"session_id":"s-1","hook_event_name":"\#(name)","tool_name":"\#(tool)","tool_input":{"command":"\#(command)"}}"#
        }

        XCTAssertEqual(try run(event("PreToolUse", "Read")), "reading")
        XCTAssertEqual(try run(event("PreToolUse", "Edit")), "editing")
        XCTAssertEqual(try run(event("PreToolUse", "Bash", "swift test --filter A")), "testing")
        XCTAssertEqual(try run(event("PostToolUseFailure", "Bash", "swift test")), "testsFailed")
        XCTAssertEqual(try run(event("PostToolUse", "Bash", "ls")), "thinking")
        XCTAssertEqual(try run(event("PermissionRequest", "Bash")), "asking")
        XCTAssertEqual(try run(#"{"session_id":"s-1","hook_event_name":"Stop"}"#), "done")
        XCTAssertEqual(try run(#"{"session_id":"../x","hook_event_name":"Stop"}"#), "done")
        XCTAssertEqual(try run("not json"), "done")
    }
}
