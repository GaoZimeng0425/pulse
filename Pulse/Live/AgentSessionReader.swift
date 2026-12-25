import Foundation
import GRDB
import PulseCore

// MARK: - AI 助手会话文件读源(智能体 tab,agent-tab/01;OpenCode 段 agent-opencode/01)

//
// ~/.claude 与 ~/.zcode 的纯文件读:注册表 / 用量快照 / 会话 jsonl 尾读 / 子代理
// 目录计数 / ZCode metadata;OpenCode 段另读它自己的会话库(只读 SQL)与配置文件。都是用户自己主目录下的普通文件,无 TCC 权限;不执行
// 任何 agent,不联网。读取节奏由 AgentSessionCatalog 节流(≥5s 一轮),本层只管
// 一次性读对地方。解析与编排全在 PulseCore(AgentSessionModel,单测合成夹具)。

/// Live 读源:路径约定钉在 Open(实测 2026-11-12)——
/// - `~/.claude/sessions/<pid>.json`(活跃实例注册表)
/// - `~/.claude/usage-snapshot.json`(订阅用量)
/// - `~/.claude/projects/<cwd-slug>/<sessionId>.jsonl`(slug = cwd 的 "/"→"-")
/// - `~/.zcode/cli/agents/sess_*/agent_*/metadata.json`(近窗按文件 mtime;清单与内容分读)
/// - `~/.local/share/opencode/opencode.db` 的 `session_v2` 表(回落旧表 `session`);
///   配置 `~/.config/opencode/opencode.json(c)` 与工作目录向上的项目级配置
struct LiveAgentSessionReader: AgentSessionReading, OpenCodeSessionReading {
    /// jsonl 尾读窗口:末 128KB(末条 assistant usage 记录远小于此;窗口头部的
    /// 半行由解析器自然丢弃)。
    private static let transcriptTailBytes = 128 * 1024

    private let sessionsDirectory: URL
    private let usageSnapshotFile: URL
    private let projectsDirectory: URL
    private let zcodeAgentsDirectory: URL
    private let opencodeDatabaseFile: URL
    private let opencodeConfigDirectory: URL

    /// 无存储 FileManager(同 LiveAppCatalogSource 惯例:struct 纯函数集合,Sendable
    /// 由编译器自动合成;FileManager 每次调用点局部取 `.default`)。
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let claudeRoot = home.appendingPathComponent(".claude", isDirectory: true)
        sessionsDirectory = claudeRoot.appendingPathComponent("sessions", isDirectory: true)
        usageSnapshotFile = claudeRoot.appendingPathComponent("usage-snapshot.json")
        projectsDirectory = claudeRoot.appendingPathComponent("projects", isDirectory: true)
        zcodeAgentsDirectory = home.appending(path: ".zcode/cli/agents", directoryHint: .isDirectory)
        opencodeDatabaseFile = home.appending(path: ".local/share/opencode/opencode.db")
        opencodeConfigDirectory = home.appending(path: ".config/opencode", directoryHint: .isDirectory)
    }

    // MARK: Claude Code

    func claudeRegistryFiles() -> [Data] {
        let fileManager = FileManager.default
        let names = (try? fileManager.contentsOfDirectory(atPath: sessionsDirectory.path)) ?? []
        return names
            .filter { $0.hasSuffix(".json") }
            .compactMap { name in
                // 只认 <pid>.json;同目录的 *.key 伴生文件不是注册表。
                guard name.dropLast(".json".count).allSatisfy(\.isNumber) else { return nil }
                return try? Data(contentsOf: sessionsDirectory.appendingPathComponent(name))
            }
    }

    func claudeUsageSnapshotFile() -> Data? {
        try? Data(contentsOf: usageSnapshotFile)
    }

    func claudeTranscriptTail(cwd: String, sessionId: String) -> Data? {
        guard let url = resolveTranscript(cwd: cwd, sessionId: sessionId),
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        let window = UInt64(Self.transcriptTailBytes)
        let start = end > window ? end - window : 0
        try? handle.seek(toOffset: start)
        return try? handle.readToEnd()
    }

    func claudeSubagentCount(cwd: String, sessionId: String) -> Int {
        // 会话目录(与 jsonl 同目录,<sessionId>/subagents/agent-*.jsonl)。
        let sessionDirectory = projectsDirectory
            .appendingPathComponent(Self.slug(forCwd: cwd), isDirectory: true)
            .appendingPathComponent(sessionId, isDirectory: true)
            .appendingPathComponent("subagents", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessionDirectory.path)) ?? []
        return names.filter { $0.hasPrefix("agent-") }.count
    }

    /// jsonl 路径解析:先按 slug 公式(cwd "/"→"-"),失配回退 projects 一层目录扫描。
    private func resolveTranscript(cwd: String, sessionId: String) -> URL? {
        let fileManager = FileManager.default
        let filename = "\(sessionId).jsonl"
        let primary = projectsDirectory
            .appendingPathComponent(Self.slug(forCwd: cwd), isDirectory: true)
            .appendingPathComponent(filename)
        if fileManager.fileExists(atPath: primary.path) {
            return primary
        }
        // 回退:注册表 cwd 可能与会话落盘时的项目根不一致(如会话起于 worktree)。
        let candidates = (try? fileManager.contentsOfDirectory(atPath: projectsDirectory.path)) ?? []
        for directory in candidates where
            fileManager.fileExists(
                atPath: projectsDirectory
                    .appendingPathComponent(directory, isDirectory: true)
                    .appendingPathComponent(filename).path
            ) {
            return projectsDirectory.appendingPathComponent(directory, isDirectory: true)
                .appendingPathComponent(filename)
        }
        return nil
    }

    /// cwd → projects 目录名(实测编码:"/"→"-",首斜杠产生前导 "-")。
    private static func slug(forCwd cwd: String) -> String {
        cwd.replacingOccurrences(of: "/", with: "-")
    }

    // MARK: ZCode

    /// 清单只走 POSIX `readdir` + `stat`(agent-scan-cost,2026-11-28 实测):原先用
    /// `contentsOfDirectory` + 不带目录提示的 `appendingPathComponent` + `attributesOfItem`,
    /// 每个 agent 目录要多跑两三次 getattrlist 与整套属性字典,本机 1146 个目录一轮
    /// ~100ms+;同样的遍历 readdir + stat 约 20ms。内容不在这里读(编排器按修改时间增量)。
    func zcodeAgentMetadataCandidates(lookback: TimeInterval, now: Date) -> [ZCodeMetadataCandidate] {
        let cutoff = now.addingTimeInterval(-lookback)
        let root = zcodeAgentsDirectory.path
        // 每会话:收集近窗 metadata,按 agent 数上限截(新者优先),全空(近窗无更新)
        // 不进结果;会话按最新 agent mtime 排序并按上限截。
        var sessions: [[ZCodeMetadataCandidate]] = []
        for name in Self.entryNames(in: root) where name.hasPrefix("sess_") {
            let sessionPath = root + "/" + name
            var files: [ZCodeMetadataCandidate] = []
            for agent in Self.entryNames(in: sessionPath) where agent.hasPrefix("agent_") {
                let path = sessionPath + "/" + agent + "/metadata.json"
                guard let mtime = Self.modificationDate(atPath: path), mtime >= cutoff else { continue }
                files.append(ZCodeMetadataCandidate(session: name, path: path, modifiedAt: mtime))
            }
            guard !files.isEmpty else { continue }
            files.sort { $0.modifiedAt > $1.modifiedAt }
            sessions.append(Array(files.prefix(AgentSessionCatalog.maxZCodeAgentsPerSession)))
        }
        sessions.sort { ($0.first?.modifiedAt ?? .distantPast) > ($1.first?.modifiedAt ?? .distantPast) }
        return Array(sessions.prefix(AgentSessionCatalog.maxZCodeSessions).joined())
    }

    func zcodeAgentMetadata(atPath path: String) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    // MARK: OpenCode

    /// 会话表的列(与 OpenCode 会话行的字段一一对应)。列名是 OpenCode 的私有 schema:
    /// 可选列缺了就在 SELECT 里补 NULL(行里如实为 nil);id / directory 缺了整表不识别。
    private static let openCodeSessionColumns = [
        "id", "parent_id", "directory", "title", "agent", "model",
        "time_created", "time_updated", "time_archived",
        "tokens_input", "tokens_output", "tokens_reasoning", "tokens_cache_read", "tokens_cache_write",
    ]

    func opencodeSessions(in directories: [String]) -> [OpenCodeSessionRecord] {
        guard !directories.isEmpty,
              FileManager.default.fileExists(atPath: opencodeDatabaseFile.path)
        else { return [] }
        // 只读硬保证用 PRAGMA query_only 而不是 SQLite readonly 模式:WAL 库的 -shm
        // 需要可创建(ZCode 用量库同款,LiveAgentUsageReader)。busy 3 秒防 OpenCode
        // 后台服务大事务写入的瞬间偶发繁忙。
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA query_only = 1")
        }
        configuration.busyMode = .timeout(3)
        guard let database = try? DatabaseQueue(path: opencodeDatabaseFile.path, configuration: configuration) else {
            return []
        }

        // 任一步失败(打不开 / 查询出错)都安静返回空:库在、表在不在是 OpenCode 的事。
        return (try? database.read { db -> [OpenCodeSessionRecord] in
            // 现行表 session_v2;没有再试旧表 session(v2.6.7 起只写前者,旧表留作回落)。
            let table = ["session_v2", "session"].first { table in
                (try? db.tableExists(table)) == true
            }
            guard let table else { return [] }
            let names = Set(((try? db.columns(in: table)) ?? []).map(\.name))
            guard names.contains("id"), names.contains("directory") else { return [] }
            let selectList = Self.openCodeSessionColumns
                .map { names.contains($0) ? $0 : "NULL AS \($0)" }
                .joined(separator: ", ")
            let placeholders = Array(repeating: "?", count: directories.count).joined(separator: ",")
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT \(selectList) FROM \(table) WHERE directory IN (\(placeholders))",
                arguments: StatementArguments(directories)
            )
            // 顶层、子会话、已归档的原样带回——筛不筛是内核(OpenCodeSessionAssembler)的事。
            return rows.compactMap { row in
                OpenCodeSessionRecord(columns: OpenCodeSessionColumns(
                    id: row["id"] as String?,
                    parentID: row["parent_id"] as String?,
                    directory: row["directory"] as String?,
                    title: row["title"] as String?,
                    agent: row["agent"] as String?,
                    model: row["model"] as String?,
                    createdMs: row["time_created"] as Int64?,
                    updatedMs: row["time_updated"] as Int64?,
                    archivedMs: row["time_archived"] as Int64?,
                    inputTokens: row["tokens_input"] as Int64?,
                    outputTokens: row["tokens_output"] as Int64?,
                    reasoningTokens: row["tokens_reasoning"] as Int64?,
                    cacheReadTokens: row["tokens_cache_read"] as Int64?,
                    cacheWriteTokens: row["tokens_cache_write"] as Int64?
                ))
            }
        }) ?? []
    }

    /// 配置清单:项目级(路径推导在内核 `OpenCodeConfig`)在前、全局在后,只留存在的。
    /// 全局按 XDG 默认位置取;`XDG_CONFIG_HOME` 另设的不追——那要读别的进程的环境。
    func opencodeConfigCandidates(cwd: String) -> [OpenCodeConfigFileRef] {
        let global = OpenCodeConfig.fileNames.map { opencodeConfigDirectory.appending(path: $0).path }
        return (OpenCodeConfig.candidatePaths(cwd: cwd) + global).compactMap { path in
            Self.modificationDate(atPath: path).map { OpenCodeConfigFileRef(path: path, modifiedAt: $0) }
        }
    }

    func opencodeConfigFile(atPath path: String) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    /// 目录项名(不含 . / ..);目录不存在或不可读返回空。
    private static func entryNames(in directory: String) -> [String] {
        guard let handle = opendir(directory) else { return [] }
        defer { closedir(handle) }
        var names: [String] = []
        while let entry = readdir(handle) {
            var nameBuffer = entry.pointee.d_name
            let name = withUnsafeBytes(of: &nameBuffer) { raw in
                String(bytes: raw.prefix(Int(entry.pointee.d_namlen)), encoding: .utf8)
            }
            if let name, name != ".", name != ".." {
                names.append(name)
            }
        }
        return names
    }

    /// 文件修改时间(纳秒精度——编排器拿它判「变没变」);不存在返回 nil。
    private static func modificationDate(atPath path: String) -> Date? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let spec = info.st_mtimespec
        return Date(timeIntervalSince1970: TimeInterval(spec.tv_sec) + TimeInterval(spec.tv_nsec) / 1_000_000_000)
    }
}
