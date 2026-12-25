import GRDB
@testable import Pulse
@testable import PulseCore
import XCTest

/// LiveAgentSessionReader 的文件面 smoke(智能体 tab,agent-tab/01):合成临时
/// 目录冒充 home,钉路径约定 / 尾读 / slug 回退 / mtime 近窗过滤。不读真实
/// ~/.claude 与 ~/.zcode,负载极小(个位数小文件)。
final class AgentSessionReaderTests: XCTestCase {
    private var home: URL!
    private var reader: LiveAgentSessionReader!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-reader-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        reader = LiveAgentSessionReader(home: home)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    // MARK: - 夹具

    private func directory(_ path: String) throws -> URL {
        let url = home.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func write(_ text: String, to path: String, mtime: Date? = nil) throws -> URL {
        let url = home.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try text.data(using: .utf8)?.write(to: url)
        if let mtime {
            try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
        }
        return url
    }

    /// 与内核测试同款的末条 assistant 行。
    private static let assistantLine = """
    {"type":"assistant","message":{"model":"claude-opus-5-5","usage":{"input_tokens":2,"cache_read_input_tokens":479870,"cache_creation_input_tokens":425,"output_tokens":202}},"timestamp":"2026-11-12T08:15:08.276Z"}
    """

    // MARK: - Claude Code

    func testRegistryReadsOnlyPidJsonFiles() throws {
        try directory(".claude/sessions")
        try write(
            #"{"pid":123,"sessionId":"s1","cwd":"/Users/x/pulse","startedAt":1000,"status":"busy"}"#,
            to: ".claude/sessions/123.json"
        )
        // 伴生 key 与非纯数字名都不是注册表。
        try write("{}", to: ".claude/sessions/123.deadbeef.key")
        try write("{}", to: ".claude/sessions/readme.json")

        let entries = reader.claudeRegistryFiles().compactMap(ClaudeSessionRegistry.parse)
        XCTAssertEqual(entries.map(\.pid), [123])
        XCTAssertEqual(entries.first?.status, "busy")
    }

    func testUsageSnapshotReads() throws {
        try write(
            #"{"five_hour":{"used_percentage":17,"resets_at":"2026-11-12T12:00:00.000Z"}}"#,
            to: ".claude/usage-snapshot.json"
        )
        XCTAssertEqual(
            reader.claudeUsageSnapshotFile().flatMap(ClaudeUsageSnapshot.parse)?.fiveHour?.usedPercentage,
            17
        )
    }

    func testTranscriptTailResolvesSlugAndFallsBack() throws {
        try directory(".claude/projects/-Users-x-pulse")
        try write(Self.assistantLine, to: ".claude/projects/-Users-x-pulse/s1.jsonl")

        // cwd 公式命中(-Users-x-pulse)。
        let direct = reader.claudeTranscriptTail(cwd: "/Users/x/pulse", sessionId: "s1")
            .flatMap(ClaudeTranscriptTail.parse)
        XCTAssertEqual(direct?.context?.contextTokens, 479_872)

        // cwd 公式失配(会话起于别处)→ 回退 projects 一层扫描仍找到。
        let fallback = reader.claudeTranscriptTail(cwd: "/Users/x/other", sessionId: "s1")
            .flatMap(ClaudeTranscriptTail.parse)
        XCTAssertEqual(fallback?.context?.model, "claude-opus-5-5")

        // 完全不存在 → nil。
        XCTAssertNil(reader.claudeTranscriptTail(cwd: "/Users/x/gone", sessionId: "s9"))
    }

    func testSubagentCountCountsAgentFiles() throws {
        try directory(".claude/projects/-Users-x-pulse/s1/subagents")
        try write("{}", to: ".claude/projects/-Users-x-pulse/s1/subagents/agent-a.jsonl")
        try write("{}", to: ".claude/projects/-Users-x-pulse/s1/subagents/agent-b.jsonl")
        try write("{}", to: ".claude/projects/-Users-x-pulse/s1/subagents/notes.txt")
        XCTAssertEqual(reader.claudeSubagentCount(cwd: "/Users/x/pulse", sessionId: "s1"), 2)
        XCTAssertEqual(reader.claudeSubagentCount(cwd: "/Users/x/pulse", sessionId: "s2"), 0)
    }

    // MARK: - ZCode

    func testZCodeMetadataFiltersByMtimeLookback() throws {
        let now = Date()
        let fresh = now.addingTimeInterval(-60)
        let stale = now.addingTimeInterval(-48 * 3600)
        let meta = #"{"agentId":"agent_x","status":"completed","updatedAt":"2026-11-12T07:55:23.231Z","workspaceRoot":"/Users/x/pulse","profileId":"Explore","totalTokens":556100}"#
        try write(meta, to: ".zcode/cli/agents/sess_fresh/agent_a/metadata.json", mtime: fresh)
        try write(meta, to: ".zcode/cli/agents/sess_stale/agent_x/metadata.json", mtime: stale)

        let candidates = reader.zcodeAgentMetadataCandidates(lookback: 24 * 3600, now: now)
        XCTAssertEqual(candidates.map(\.session), ["sess_fresh"])
        // 修改时间按文件真值上报(编排器靠它判增量),内容另按路径读。
        XCTAssertEqual(candidates[0].modifiedAt.timeIntervalSince1970, fresh.timeIntervalSince1970, accuracy: 0.001)
        let data = try XCTUnwrap(reader.zcodeAgentMetadata(atPath: candidates[0].path))
        XCTAssertEqual(ZCodeAgentMetadata.parse(data)?.totalTokens, 556_100)
        XCTAssertNil(reader.zcodeAgentMetadata(atPath: candidates[0].path + ".gone"))
    }

    // MARK: - OpenCode(agent-opencode/01)

    /// 建假会话库(GRDB 不建父目录,先自建 `.local/share/opencode/`)。
    private func makeOpenCodeDatabase() throws -> DatabaseQueue {
        let dbURL = home.appending(path: ".local/share/opencode/opencode.db")
        try FileManager.default.createDirectory(
            at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        return try DatabaseQueue(path: dbURL.path)
    }

    private static let openCodeColumns = "(id, parent_id, directory, title, agent, model, time_created, time_updated, time_archived, tokens_input, tokens_output, tokens_reasoning, tokens_cache_read, tokens_cache_write)"

    private func insertOpenCodeSession(_ db: DatabaseQueue, _ values: String) throws {
        try db.write { db in
            try db.execute(sql: "INSERT INTO session_v2 \(Self.openCodeColumns) VALUES (\(values))")
        }
    }

    func testOpenCodeSessionsReadsCurrentTableForTheAskedDirectoriesOnly() throws {
        let db = try makeOpenCodeDatabase()
        try db.write { db in
            try db.execute(sql: """
            CREATE TABLE session_v2 (
                id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT NOT NULL, title TEXT, agent TEXT,
                model TEXT, time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL, time_archived INTEGER,
                tokens_input INTEGER, tokens_output INTEGER, tokens_reasoning INTEGER,
                tokens_cache_read INTEGER, tokens_cache_write INTEGER
            )
            """)
        }
        try insertOpenCodeSession(
            db,
            "'ses_top', NULL, '/Users/x/pulse', 'Fix login', 'build', '{\"id\":\"glm-5.3\",\"providerID\":\"p\",\"variant\":\"max\"}', 1700000000000, 1700000060000, NULL, 100, 20, 5, 900, 30"
        )
        try insertOpenCodeSession(
            db,
            "'ses_child', 'ses_top', '/Users/x/pulse', 'sub', 'explore', NULL, 1700000005000, 1700000005000, NULL, 1, 2, 0, 0, 0"
        )
        try insertOpenCodeSession(
            db,
            "'ses_archived', NULL, '/Users/x/pulse', 'Old', NULL, NULL, 1600000000000, 1600000000000, 1600000001000, 0, 0, 0, 0, 0"
        )
        try insertOpenCodeSession(
            db,
            "'ses_other', NULL, '/Users/x/nemo', 'Elsewhere', NULL, NULL, 1700000000000, 1700000000000, NULL, 0, 0, 0, 0, 0"
        )

        let records = reader.opencodeSessions(in: ["/Users/x/pulse"])
        // 顶层、子会话、已归档的原样带回(筛不筛是内核的事);别的目录不带。
        XCTAssertEqual(Set(records.map(\.id)), ["ses_top", "ses_child", "ses_archived"])
        let top = try XCTUnwrap(records.first { $0.id == "ses_top" })
        XCTAssertEqual(top.directory, "/Users/x/pulse")
        XCTAssertEqual(top.title, "Fix login")
        XCTAssertEqual(top.agent, "build")
        XCTAssertEqual(top.model?.displayName, "glm-5.3#max")
        XCTAssertEqual(top.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(top.updatedAt, Date(timeIntervalSince1970: 1_700_000_060))
        XCTAssertFalse(top.isArchived)
        XCTAssertEqual(top.tokens.total, 1055)
        let child = try XCTUnwrap(records.first { $0.id == "ses_child" })
        XCTAssertEqual(child.parentID, "ses_top")
        XCTAssertEqual(child.agent, "explore")
        XCTAssertTrue(reader.opencodeSessions(in: []).isEmpty)
    }

    func testOpenCodeSessionsFallsBackToLegacySessionTable() throws {
        let db = try makeOpenCodeDatabase()
        try db.write { db in
            try db.execute(sql: """
            CREATE TABLE session (
                id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT NOT NULL, title TEXT, agent TEXT,
                model TEXT, time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL, time_archived INTEGER,
                tokens_input INTEGER, tokens_output INTEGER, tokens_reasoning INTEGER,
                tokens_cache_read INTEGER, tokens_cache_write INTEGER
            )
            """)
        }
        try db.write { db in
            try db.execute(sql: """
            INSERT INTO session \(Self.openCodeColumns)
            VALUES ('ses_legacy', NULL, '/Users/x/pulse', 'Old row', NULL, NULL, 1600000000000, 1600000000000, NULL, 7, 3, 0, 0, 0)
            """)
        }
        let records = reader.opencodeSessions(in: ["/Users/x/pulse"])
        XCTAssertEqual(records.map(\.id), ["ses_legacy"])
        XCTAssertEqual(records.first?.tokens.total, 10)
    }

    func testOpenCodeSessionsIsEmptyWithoutDatabaseOrUsableTable() throws {
        XCTAssertTrue(reader.opencodeSessions(in: ["/Users/x/pulse"]).isEmpty) // 库不存在

        let db = try makeOpenCodeDatabase()
        try db.write { db in
            try db.execute(sql: "CREATE TABLE unrelated (id TEXT PRIMARY KEY)")
        }
        XCTAssertTrue(reader.opencodeSessions(in: ["/Users/x/pulse"]).isEmpty) // 没有会话表

        // 有表但缺 directory 列(将来改了 schema):安静返回空,不抛、不崩。
        try db.write { db in
            try db.execute(sql: "CREATE TABLE session_v2 (id TEXT PRIMARY KEY)")
            try db.execute(sql: "INSERT INTO session_v2 VALUES ('ses_1')")
        }
        XCTAssertTrue(reader.opencodeSessions(in: ["/Users/x/pulse"]).isEmpty)
    }

    func testOpenCodeSessionsToleratesMissingOptionalColumns() throws {
        let db = try makeOpenCodeDatabase()
        try db.write { db in
            try db
                .execute(
                    sql: "CREATE TABLE session_v2 (id TEXT PRIMARY KEY, directory TEXT NOT NULL, time_updated INTEGER)"
                )
            try db.execute(sql: "INSERT INTO session_v2 VALUES ('ses_1', '/Users/x/pulse', 1700000060000)")
        }
        let records = reader.opencodeSessions(in: ["/Users/x/pulse"])
        XCTAssertEqual(records.count, 1)
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.id, "ses_1")
        XCTAssertEqual(record.directory, "/Users/x/pulse")
        XCTAssertEqual(record.updatedAt, Date(timeIntervalSince1970: 1_700_000_060))
        XCTAssertNil(record.createdAt)
        XCTAssertNil(record.model)
        XCTAssertNil(record.title)
        XCTAssertNil(record.agent)
        XCTAssertEqual(record.tokens.total, 0)
    }

    func testOpenCodeConfigCandidatesListExistingFilesInPrecedenceOrder() throws {
        try write("{}", to: ".config/opencode/opencode.json")
        try write("{}", to: "opencode.jsonc")
        try write("{}", to: ".opencode/opencode.json")
        try write("{}", to: "unrelated.json")

        let candidates = reader.opencodeConfigCandidates(cwd: home.path)
        let expected = [".opencode/opencode.json", "opencode.jsonc", ".config/opencode/opencode.json"]
            .map { home.appending(path: $0).path }
        XCTAssertEqual(candidates.map(\.path), expected) // .opencode/ 里 → 直接 → 全局

        let attributes = try FileManager.default.attributesOfItem(atPath: expected[0])
        let modifiedAt = try XCTUnwrap(attributes[.modificationDate] as? Date)
        XCTAssertEqual(
            candidates[0].modifiedAt.timeIntervalSince1970,
            modifiedAt.timeIntervalSince1970,
            accuracy: 0.001
        )
        XCTAssertEqual(reader.opencodeConfigFile(atPath: expected[1]), Data("{}".utf8))
        XCTAssertNil(reader.opencodeConfigFile(atPath: expected[1] + ".gone"))
    }
}
