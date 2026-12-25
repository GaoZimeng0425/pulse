@testable import PulseCore
import XCTest

/// OpenCode 会话内核(agent-opencode/01):实例识别 / 会话行与模型解析 / 进程 → 会话
/// 映射 / 配置默认值。夹具全合成(列名与 JSON 形状取自 2026-12-25 本机 opencode v2.6.7
/// 的 `session_v2` 表),不读真实 ~/.local/share/opencode。
final class OpenCodeSessionModelTests: XCTestCase {
    // MARK: - 夹具

    private static let executable = "/Users/x/.bun/install/global/node_modules/@opencode/cli/bin/opencode.exe"
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// 一个 OpenCode 进程:`args` 是 argv[0] 之后的部分(nil = argv 读不到)。
    private func opencodeProcess(
        pid: pid_t = 100,
        args: [String]?,
        executable: String = OpenCodeSessionModelTests.executable,
        cwd: String? = "/Users/x/pulse",
        startTime: Date? = OpenCodeSessionModelTests.start
    ) -> RawProcess {
        RawProcess(
            pid: pid,
            parentPID: 1,
            executablePath: executable,
            argv: args.map { ["opencode"] + $0 } ?? [],
            cwd: cwd,
            startTime: startTime
        )
    }

    // MARK: - 实例识别

    func testDetectExcludesServiceAndUtilitySubcommands() {
        let processes = [
            opencodeProcess(pid: 1, args: ["serve", "--service"], cwd: "/Users/x"),
            opencodeProcess(pid: 2, args: ["session", "list"]),
            opencodeProcess(pid: 3, args: ["service", "status"]),
            opencodeProcess(pid: 4, args: ["upgrade"]),
            opencodeProcess(pid: 5, args: ["some-future-subcommand"]),
        ]
        XCTAssertTrue(OpenCodeInstanceDetector.detect(in: processes).isEmpty)
    }

    func testDetectTakesTUIAndSessionHoldingSubcommandsWithTheirMode() {
        let processes = [
            opencodeProcess(pid: 11, args: []),
            opencodeProcess(pid: 12, args: ["."]),
            opencodeProcess(pid: 13, args: ["--standalone", "--session", "ses_1"]),
            opencodeProcess(pid: 14, args: ["run", "-m", "a/b", "fix it"]),
            opencodeProcess(pid: 15, args: ["mini"]),
            opencodeProcess(pid: 16, args: ["acp"]),
        ]
        let instances = OpenCodeInstanceDetector.detect(in: processes)
        XCTAssertEqual(instances.map(\.pid), [11, 12, 13, 14, 15, 16])
        XCTAssertEqual(instances.map(\.mode), [.tui, .tui, .tui, .run, .mini, .acp])
        XCTAssertEqual(instances.first?.cwd, "/Users/x/pulse")
        XCTAssertEqual(instances.first?.startTime, Self.start)
        XCTAssertEqual(instances.last?.argv, ["opencode", "acp"])
    }

    func testDetectIgnoresOtherExecutablesAndUnreadableArgv() {
        let processes = [
            opencodeProcess(pid: 21, args: [], executable: "/usr/local/bin/opencode-wrapper"),
            opencodeProcess(pid: 22, args: [], executable: "/Applications/OpenCode.app/Contents/MacOS/OpenCode Helper"),
            // 服务与 TUI 靠子命令区分,argv 读不到就不认——宁可漏列,不把后台服务当成会话。
            opencodeProcess(pid: 23, args: nil),
            RawProcess(
                pid: 24,
                parentPID: 1,
                executablePath: "/bin/zsh",
                argv: ["zsh", "-c", "opencode run"],
                cwd: "/tmp"
            ),
        ]
        XCTAssertTrue(OpenCodeInstanceDetector.detect(in: processes).isEmpty)
    }

    func testDetectAcceptsExecutableWithoutExeSuffixAndCaseInsensitiveName() {
        let processes = [
            opencodeProcess(pid: 31, args: [], executable: "/opt/homebrew/bin/opencode"),
            opencodeProcess(pid: 32, args: [], executable: "/Users/x/bin/OpenCode.exe"),
        ]
        XCTAssertEqual(OpenCodeInstanceDetector.detect(in: processes).map(\.pid), [31, 32])
    }

    // MARK: - 模型引用解析

    func testModelRefParsesSessionColumnJSON() {
        let withVariant = OpenCodeModelRef.parse(
            sessionJSON: #"{"id":"glm-5.3","providerID":"zhipuai-coding-plan","variant":"max"}"#
        )
        XCTAssertEqual(
            withVariant,
            OpenCodeModelRef(providerID: "zhipuai-coding-plan", modelID: "glm-5.3", variant: "max")
        )
        XCTAssertEqual(withVariant?.displayName, "glm-5.3#max")

        let plain = OpenCodeModelRef.parse(sessionJSON: #"{"id":"glm-5.1","providerID":"zhipuai-coding-plan"}"#)
        XCTAssertEqual(plain?.displayName, "glm-5.1")
        XCTAssertEqual(plain?.variant, nil)
    }

    func testModelRefSessionJSONRejectsMissingIDAndMalformed() {
        XCTAssertNil(OpenCodeModelRef.parse(sessionJSON: #"{"providerID":"opencode"}"#))
        XCTAssertNil(OpenCodeModelRef.parse(sessionJSON: #"{"id":""}"#))
        XCTAssertNil(OpenCodeModelRef.parse(sessionJSON: "not json"))
    }

    func testModelRefParsesReferenceString() {
        XCTAssertEqual(
            OpenCodeModelRef.parse(reference: "zhipuai-coding-plan/glm-5.3#high"),
            OpenCodeModelRef(providerID: "zhipuai-coding-plan", modelID: "glm-5.3", variant: "high")
        )
        let noVariant = OpenCodeModelRef.parse(reference: "anthropic/claude-sonnet-5-5")
        XCTAssertEqual(noVariant?.modelID, "claude-sonnet-5-5")
        XCTAssertNil(noVariant?.variant)
        // 只给模型名也认:显示名要的就是模型 id。
        XCTAssertEqual(OpenCodeModelRef.parse(reference: "glm-5.3")?.modelID, "glm-5.3")
        XCTAssertNil(OpenCodeModelRef.parse(reference: "a/"))
        XCTAssertNil(OpenCodeModelRef.parse(reference: "#high"))
        XCTAssertNil(OpenCodeModelRef.parse(reference: ""))
    }

    // MARK: - CLI 参数

    private func instance(_ args: [String], mode: OpenCodeInstance.LaunchMode) -> OpenCodeInstance {
        OpenCodeInstance(pid: 1, cwd: "/Users/x/pulse", argv: ["opencode"] + args, startTime: nil, mode: mode)
    }

    func testCLIFlagReadsRunModelInAllThreeSpellings() {
        XCTAssertEqual(
            OpenCodeModelResolver.cliFlag(in: instance(["run", "--model", "a/b", "fix"], mode: .run))?.displayName,
            "b"
        )
        XCTAssertEqual(
            OpenCodeModelResolver.cliFlag(in: instance(["run", "--model=a/b#c", "fix"], mode: .run))?.displayName,
            "b#c"
        )
        XCTAssertEqual(
            OpenCodeModelResolver.cliFlag(in: instance(["run", "fix", "-m", "a/b"], mode: .run))?.modelID,
            "b"
        )
    }

    func testCLIFlagIgnoresOtherModesAndValuelessFlag() {
        // 顶层 `opencode`(TUI)没有模型参数——同样的参数出现在 TUI 上不当作模型来源。
        XCTAssertNil(OpenCodeModelResolver.cliFlag(in: instance(["--model", "a/b"], mode: .tui)))
        // 有键无值(参数后没有下一项)。
        XCTAssertNil(OpenCodeModelResolver.cliFlag(in: instance(["run", "fix", "--model"], mode: .run)))
        // 提示词正文里的字样不是独立的一项。
        XCTAssertNil(OpenCodeModelResolver.cliFlag(in: instance(["run", "mention --model here"], mode: .run)))
        XCTAssertNil(OpenCodeModelResolver.cliFlag(in: instance(["run", "fix"], mode: .run)))
    }

    // MARK: - 会话行

    private func columns(
        id: String? = "ses_1",
        parentID: String? = nil,
        directory: String? = "/Users/x/pulse",
        title: String? = "Fix login",
        agent: String? = "build",
        model: String? = #"{"id":"glm-5.3","providerID":"zhipuai-coding-plan","variant":"max"}"#,
        createdMs: Int64? = 1_700_000_000_000,
        updatedMs: Int64? = 1_700_000_060_000,
        archivedMs: Int64? = nil,
        input: Int64? = 100,
        output: Int64? = 20,
        reasoning: Int64? = 5,
        cacheRead: Int64? = 900,
        cacheWrite: Int64? = 30
    ) -> OpenCodeSessionColumns {
        OpenCodeSessionColumns(
            id: id, parentID: parentID, directory: directory, title: title, agent: agent, model: model,
            createdMs: createdMs, updatedMs: updatedMs, archivedMs: archivedMs,
            inputTokens: input, outputTokens: output, reasoningTokens: reasoning,
            cacheReadTokens: cacheRead, cacheWriteTokens: cacheWrite
        )
    }

    func testRecordReadsColumnsAndSplitsTokensIntoPromptAndCompletion() throws {
        let record = try XCTUnwrap(OpenCodeSessionRecord(columns: columns()))
        XCTAssertEqual(record.id, "ses_1")
        XCTAssertNil(record.parentID)
        XCTAssertEqual(record.directory, "/Users/x/pulse")
        XCTAssertEqual(record.title, "Fix login")
        XCTAssertEqual(record.agent, "build")
        XCTAssertEqual(record.model?.displayName, "glm-5.3#max")
        XCTAssertEqual(record.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(record.updatedAt, Date(timeIntervalSince1970: 1_700_000_060))
        XCTAssertFalse(record.isArchived)
        // 输入侧 = 不含缓存的输入 + 缓存读 + 缓存写;输出侧 = 输出 + 推理。
        XCTAssertEqual(record.tokens.promptTotal, 1030)
        XCTAssertEqual(record.tokens.completionTotal, 25)
        XCTAssertEqual(record.tokens.total, 1055)
    }

    /// 注脚三态(验收「全 0 与无会话两种空态文案不同」):没对上会话 =「未找到会话记录」,
    /// 对上了但还没用量 =「尚无请求」,有用量 = 输入 / 输出两段(输入含缓存读写)。
    func testTokenCaptionSeparatesNoSessionFromNoRequestsAndSplitsInputOutput() throws {
        func status(_ tokens: OpenCodeTokenCounts?) -> OpenCodeAgentSessionStatus {
            OpenCodeAgentSessionStatus(
                pid: 1, projectName: "pulse", cwd: "/Users/x/pulse", mode: .tui, title: nil,
                agentName: nil, model: nil, ageSeconds: nil, tokens: tokens, childSessionCount: 0
            )
        }
        XCTAssertEqual(status(nil).tokenCaption, "未找到会话记录")
        XCTAssertEqual(
            status(OpenCodeTokenCounts(input: 0, output: 0, reasoning: 0, cacheRead: 0, cacheWrite: 0)).tokenCaption,
            "尚无请求"
        )
        let record = try XCTUnwrap(OpenCodeSessionRecord(columns: columns()))
        XCTAssertEqual(status(record.tokens).tokenCaption, "输入 1k · 输出 25")
    }

    func testRecordDropsRowsWithoutIDOrDirectory() {
        XCTAssertNil(OpenCodeSessionRecord(columns: columns(id: nil)))
        XCTAssertNil(OpenCodeSessionRecord(columns: columns(id: "  ")))
        XCTAssertNil(OpenCodeSessionRecord(columns: columns(directory: nil)))
    }

    func testRecordKeepsUnknownsUnknownAndClampsNegativeTokens() {
        let blank = OpenCodeSessionRecord(columns: columns(
            title: nil,
            agent: nil,
            model: nil,
            createdMs: nil,
            updatedMs: nil,
            input: nil,
            output: nil,
            reasoning: nil,
            cacheRead: nil,
            cacheWrite: nil
        ))
        XCTAssertNil(blank?.title)
        XCTAssertNil(blank?.agent)
        XCTAssertNil(blank?.model)
        XCTAssertNil(blank?.createdAt)
        XCTAssertEqual(blank?.tokens.total, 0) // 列全缺 = 没有用量记录,合计如实为 0

        let archived = OpenCodeSessionRecord(columns: columns(archivedMs: 1_700_000_100_000))
        XCTAssertEqual(archived?.isArchived, true)

        let negative = OpenCodeSessionRecord(columns: columns(input: -5, output: 7))
        XCTAssertEqual(negative?.tokens.total, 942) // -5 钳 0:输入侧 0 + 900 + 30,输出侧 7 + 5
        XCTAssertNil(OpenCodeSessionRecord(columns: columns(model: "{oops"))?.model)
    }

    func testRecordFlattensAndTruncatesTitle() throws {
        let long = String(repeating: "很长的标题", count: 40)
        let record = try XCTUnwrap(OpenCodeSessionRecord(columns: columns(title: "  第一行\n第二行 \(long)  ")))
        let title = try XCTUnwrap(record.title)
        XCTAssertFalse(title.contains("\n"))
        XCTAssertEqual(title.count, 120)
        XCTAssertTrue(title.hasPrefix("第一行 第二行 很长的标题"))
        XCTAssertEqual(OpenCodeSessionRecord(columns: columns(title: "   \n "))?.title, nil)
    }

    // MARK: - 配置默认模型

    func testConfigDefaultModelReadsPlainJSON() {
        let json = #"{"$schema":"https://opencode.ai/config.json","model":"zhipuai-coding-plan/glm-5.3","provider":{"zhipuai-coding-plan":{"option":{"apiKey":"{env:KEY}"}}}}"#
        XCTAssertEqual(OpenCodeConfig.defaultModel(in: Data(json.utf8))?.displayName, "glm-5.3")
    }

    func testConfigDefaultModelToleratesJSONC() {
        let jsonc = """
        {
          // 默认模型
          "model": "anthropic/claude-sonnet-5-5#high", /* 行尾注释 */
          "plugin": ["one", "two",],
        }
        """
        XCTAssertEqual(OpenCodeConfig.defaultModel(in: Data(jsonc.utf8))?.displayName, "claude-sonnet-5-5#high")
    }

    func testConfigDefaultModelIgnoresCommentedOutKey() {
        let jsonc = """
        {
          // "model": "a/old",
          "model": "a/new"
        }
        """
        XCTAssertEqual(OpenCodeConfig.defaultModel(in: Data(jsonc.utf8))?.modelID, "new")
    }

    func testConfigDefaultModelRejectsSubstitutionMissingKeyAndMalformed() {
        // 替换语法由 OpenCode 用它自己进程的环境展开,这里无从得知——不解析,视为未知。
        XCTAssertNil(OpenCodeConfig.defaultModel(in: Data(#"{"model":"{env:OPENCODE_MODEL}"}"#.utf8)))
        XCTAssertNil(OpenCodeConfig.defaultModel(in: Data(#"{"small_model":"a/b"}"#.utf8)))
        XCTAssertNil(OpenCodeConfig.defaultModel(in: Data(#"{"model":123}"#.utf8)))
        XCTAssertNil(OpenCodeConfig.defaultModel(in: Data("not json".utf8)))
    }

    /// 「没定义」与「定义了但解不出」要分得开:前者继续找下一个文件,后者到此为止。
    func testConfigOutcomeSeparatesUndefinedFromUnresolved() {
        func outcome(_ json: String) -> OpenCodeConfig.DefaultModelOutcome {
            OpenCodeConfig.defaultModelOutcome(in: Data(json.utf8))
        }
        // 没写 model / 整个文件不是 JSON:说不上它定没定。
        XCTAssertEqual(outcome(#"{"plugin":["x"]}"#), .undefined)
        XCTAssertEqual(outcome("not json"), .undefined)
        // 写了 model 但这里解不出:替换语法、不是字符串、引用串本身不合法。
        XCTAssertEqual(outcome(#"{"model":"{env:MODEL}"}"#), .unresolved)
        XCTAssertEqual(outcome(#"{"model":"{file:./model.txt}"}"#), .unresolved)
        XCTAssertEqual(outcome(#"{"model":123}"#), .unresolved)
        XCTAssertEqual(outcome(#"{"model":"a/"}"#), .unresolved)
        XCTAssertEqual(
            outcome(#"{"model":"a/b#c"}"#),
            .model(OpenCodeModelRef(providerID: "a", modelID: "b", variant: "c"))
        )
    }

    func testConfigCandidatePathsPutsDotOpencodeConfigsAboveDirectOnesNearestFirst() {
        XCTAssertEqual(OpenCodeConfig.candidatePaths(cwd: "/Users/x/pulse"), [
            "/Users/x/pulse/.opencode/opencode.json",
            "/Users/x/pulse/.opencode/opencode.jsonc",
            "/Users/x/.opencode/opencode.json",
            "/Users/x/.opencode/opencode.jsonc",
            "/Users/.opencode/opencode.json",
            "/Users/.opencode/opencode.jsonc",
            "/.opencode/opencode.json",
            "/.opencode/opencode.jsonc",
            "/Users/x/pulse/opencode.json",
            "/Users/x/pulse/opencode.jsonc",
            "/Users/x/opencode.json",
            "/Users/x/opencode.jsonc",
            "/Users/opencode.json",
            "/Users/opencode.jsonc",
            "/opencode.json",
            "/opencode.jsonc",
        ])
    }

    func testConfigCandidatePathsNeedsAbsolutePath() {
        XCTAssertTrue(OpenCodeConfig.candidatePaths(cwd: "relative/dir").isEmpty)
        XCTAssertEqual(OpenCodeConfig.candidatePaths(cwd: "/").count, 4)
    }

    // MARK: - 进程 → 会话

    private static let start1970: TimeInterval = 1_700_000_000

    private func liveInstance(
        pid: pid_t = 7,
        cwd: String? = "/Users/x/pulse",
        start: Date? = Date(timeIntervalSince1970: OpenCodeSessionModelTests.start1970),
        args: [String] = [],
        mode: OpenCodeInstance.LaunchMode = .tui
    ) -> OpenCodeInstance {
        OpenCodeInstance(pid: pid, cwd: cwd, argv: ["opencode"] + args, startTime: start, mode: mode)
    }

    private func record(
        _ id: String,
        parent: String? = nil,
        directory: String = "/Users/x/pulse",
        created: TimeInterval? = OpenCodeSessionModelTests.start1970 + 2,
        updated: TimeInterval? = OpenCodeSessionModelTests.start1970 + 50,
        archived: Bool = false,
        model: String? = #"{"id":"glm-5.3","providerID":"p"}"#
    ) -> OpenCodeSessionRecord {
        guard let record = OpenCodeSessionRecord(columns: OpenCodeSessionColumns(
            id: id, parentID: parent, directory: directory,
            title: "Fix login", agent: "build", model: model,
            createdMs: created.map { Int64($0 * 1000) },
            updatedMs: updated.map { Int64($0 * 1000) },
            archivedMs: archived ? Int64((OpenCodeSessionModelTests.start1970 + 99) * 1000) : nil,
            inputTokens: 100, outputTokens: 20, reasoningTokens: 5, cacheReadTokens: 900, cacheWriteTokens: 30
        )) else {
            preconditionFailure("夹具列齐全,构造不应失败")
        }
        return record
    }

    func testSessionPrefersOneBornAfterProcessStartEvenWhenOlderSessionWasTouchedLater() {
        let instance = liveInstance()
        let resumed = record(
            "old",
            created: OpenCodeSessionModelTests.start1970 - 900,
            updated: OpenCodeSessionModelTests.start1970 + 30
        )
        let fresh = record(
            "new",
            created: OpenCodeSessionModelTests.start1970 + 2,
            updated: OpenCodeSessionModelTests.start1970 + 10
        )
        XCTAssertEqual(OpenCodeSessionAssembler.session(for: instance, among: [resumed, fresh])?.id, "new")
        // 同样是启动后创建的,取最新创建的那个。
        let newer = record(
            "newer",
            created: OpenCodeSessionModelTests.start1970 + 20,
            updated: OpenCodeSessionModelTests.start1970 + 20
        )
        XCTAssertEqual(OpenCodeSessionAssembler.session(for: instance, among: [fresh, newer])?.id, "newer")
    }

    func testSessionFallsBackToMostRecentlyTouchedForResumedSessions() {
        let instance = liveInstance()
        let first = record(
            "a",
            created: OpenCodeSessionModelTests.start1970 - 900,
            updated: OpenCodeSessionModelTests.start1970 - 800
        )
        let touchedLater = record(
            "b",
            created: OpenCodeSessionModelTests.start1970 - 850,
            updated: OpenCodeSessionModelTests.start1970 - 100
        )
        let neverTouched = record("c", created: OpenCodeSessionModelTests.start1970 - 840, updated: nil)
        XCTAssertEqual(
            OpenCodeSessionAssembler.session(for: instance, among: [first, touchedLater, neverTouched])?.id, "b"
        )
    }

    func testSessionIgnoresChildrenArchivedAndOtherDirectories() {
        let instance = liveInstance()
        let child = record("child", parent: "top", created: OpenCodeSessionModelTests.start1970 + 3)
        let archived = record("archived", archived: true)
        let elsewhere = record("elsewhere", directory: "/Users/x/other")
        XCTAssertNil(OpenCodeSessionAssembler.session(for: instance, among: [child, archived, elsewhere]))
    }

    func testSessionToleratesSmallClockSkewAgainstProcessStart() {
        let instance = liveInstance()
        // 早 4 秒仍算启动后创建(取整与时钟读数的余量);早 6 秒就不算,只能走「被摸过」的回落。
        XCTAssertEqual(
            OpenCodeSessionAssembler.session(
                for: instance,
                among: [record("skew", created: OpenCodeSessionModelTests.start1970 - 4)]
            )?.id, "skew"
        )
        XCTAssertEqual(
            OpenCodeSessionAssembler.session(
                for: instance, among: [record(
                    "too-early",
                    created: OpenCodeSessionModelTests.start1970 - 6,
                    updated: nil
                )]
            )?.id, "too-early" // 回落仍会取到它:它是该目录里唯一未被归档的顶层会话
        )
    }

    func testSessionWithoutProcessStartTakesNewestCreated() {
        let instance = liveInstance(start: nil)
        let older = record("older", created: OpenCodeSessionModelTests.start1970 - 900)
        let newer = record("newer", created: OpenCodeSessionModelTests.start1970 + 2)
        XCTAssertEqual(OpenCodeSessionAssembler.session(for: instance, among: [older, newer])?.id, "newer")
    }

    func testSessionNeedsReadableWorkingDirectory() {
        XCTAssertNil(OpenCodeSessionAssembler.session(for: liveInstance(cwd: nil), among: [record("r")]))
    }

    // MARK: - 会话块行

    func testRowsResolveModelByPrecedenceCountChildrenAndSortNewestFirst() throws {
        let sessionModel = #"{"id":"glm-5.3","providerID":"p","variant":"max"}"#
        let pulseSession = record(
            "ses_pulse",
            created: OpenCodeSessionModelTests.start1970 + 2,
            updated: OpenCodeSessionModelTests.start1970 + 40,
            model: sessionModel
        )
        let child = record(
            "ses_child",
            parent: "ses_pulse",
            created: OpenCodeSessionModelTests.start1970 + 5,
            model: #"{"id":"glm-5-turbo","providerID":"p"}"#
        )
        let instances = [
            // 同一目录里的 run:命令行参数压过会话库。
            liveInstance(
                pid: 31,
                start: Date(timeIntervalSince1970: OpenCodeSessionModelTests.start1970 + 100),
                args: ["run", "-m", "q/flagged"],
                mode: .run
            ),
            // 续上的旧会话:TUI 的模型来自会话库。
            liveInstance(pid: 7),
            // 没有会话记录:回落到配置默认值。
            liveInstance(
                pid: 40,
                cwd: "/Users/x/nemo",
                start: Date(timeIntervalSince1970: OpenCodeSessionModelTests.start1970 + 10)
            ),
            // 什么都没有:模型未知,如实为 nil。
            liveInstance(
                pid: 50,
                cwd: "/Users/x/blank",
                start: Date(timeIntervalSince1970: OpenCodeSessionModelTests.start1970 + 5)
            ),
        ]
        let rows = OpenCodeSessionAssembler.rows(
            instances: instances,
            records: [pulseSession, child],
            configModelsByDirectory: ["/Users/x/nemo": OpenCodeModelRef(providerID: "q", modelID: "cfg")],
            now: Date(timeIntervalSince1970: OpenCodeSessionModelTests.start1970 + 150)
        )

        XCTAssertEqual(rows.map(\.pid), [31, 40, 50, 7]) // 最新启动在前
        let run = try XCTUnwrap(rows.first { $0.pid == 31 })
        XCTAssertEqual(run.mode, .run)
        XCTAssertEqual(run.model?.displayName, "flagged")
        XCTAssertEqual(run.model?.source, .cliFlag)
        XCTAssertEqual(run.title, "Fix login") // 沿用会话标题
        XCTAssertEqual(run.agentName, "build")
        XCTAssertEqual(run.tokens?.total, 1055)
        XCTAssertEqual(run.childSessionCount, 1)
        XCTAssertEqual(run.ageSeconds, 50)
        XCTAssertEqual(run.projectName, "pulse")

        let resumed = try XCTUnwrap(rows.first { $0.pid == 7 })
        XCTAssertEqual(resumed.model?.displayName, "glm-5.3#max")
        XCTAssertEqual(resumed.model?.source, .session)

        let configured = try XCTUnwrap(rows.first { $0.pid == 40 })
        XCTAssertEqual(configured.model?.displayName, "cfg")
        XCTAssertEqual(configured.model?.source, .config)
        XCTAssertNil(configured.tokens)
        XCTAssertEqual(configured.childSessionCount, 0)
        XCTAssertEqual(configured.cwd, "/Users/x/nemo")

        let unknown = try XCTUnwrap(rows.first { $0.pid == 50 })
        XCTAssertNil(unknown.model)
        XCTAssertNil(unknown.tokens)
        XCTAssertNil(unknown.title)
    }

    func testRowsDropInstancesWithoutReadableWorkingDirectory() {
        XCTAssertTrue(OpenCodeSessionAssembler.rows(
            instances: [liveInstance(cwd: nil)], records: [], configModelsByDirectory: [:], now: Date()
        ).isEmpty)
    }

    // MARK: - 编排(节流 + 配置缓存)

    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func configRef(_ path: String, modifiedAt: TimeInterval = 1) -> OpenCodeConfigFileRef {
        OpenCodeConfigFileRef(path: path, modifiedAt: Date(timeIntervalSince1970: modifiedAt))
    }

    func testCatalogNeverTouchesTheDatabaseWithoutLiveInstances() {
        let reader = FakeOpenCodeReader()
        var catalog = OpenCodeSessionCatalog()
        for offset in 0 ... 12 {
            let rows = catalog.update(
                reader: reader,
                processes: [RawProcess(
                    pid: 1,
                    parentPID: 1,
                    executablePath: "/bin/zsh",
                    argv: ["zsh"],
                    cwd: "/Users/x/pulse"
                )],
                now: t0.addingTimeInterval(TimeInterval(offset))
            )
            XCTAssertTrue(rows.isEmpty)
        }
        XCTAssertTrue(reader.sessionQueries.isEmpty)
        XCTAssertTrue(reader.configListsRequested.isEmpty)
    }

    func testCatalogBuildsRowsAndThrottlesQueriesWithinRefreshInterval() throws {
        let reader = FakeOpenCodeReader()
        reader.sessions["/Users/x/pulse"] = [record("ses_1")]
        var catalog = OpenCodeSessionCatalog(refreshInterval: 5)
        let process = opencodeProcess(pid: 9, args: [], startTime: t0.addingTimeInterval(-100))

        let first = catalog.update(reader: reader, processes: [process], now: t0)
        XCTAssertEqual(reader.sessionQueries, [["/Users/x/pulse"]])
        let row = try XCTUnwrap(first.first)
        XCTAssertEqual(row.pid, 9)
        XCTAssertEqual(row.ageSeconds, 100)

        // 节流轮:纯内存——不碰库,时长照算。
        let second = catalog.update(reader: reader, processes: [process], now: t0.addingTimeInterval(1))
        XCTAssertEqual(reader.sessionQueries.count, 1)
        XCTAssertEqual(second.first?.ageSeconds, 101)
        XCTAssertEqual(second.first?.title, "Fix login")

        // 间隔已过:再查一轮。
        _ = catalog.update(reader: reader, processes: [process], now: t0.addingTimeInterval(6))
        XCTAssertEqual(reader.sessionQueries.count, 2)
    }

    func testCatalogQueriesAtOnceWhenANewDirectoryAppears() {
        let reader = FakeOpenCodeReader()
        var catalog = OpenCodeSessionCatalog(refreshInterval: 5)
        let first = opencodeProcess(pid: 9, args: [], cwd: "/Users/x/pulse", startTime: t0)
        _ = catalog.update(reader: reader, processes: [first], now: t0)
        XCTAssertEqual(reader.sessionQueries, [["/Users/x/pulse"]])

        let second = opencodeProcess(pid: 10, args: ["run"], cwd: "/Users/x/nemo", startTime: t0.addingTimeInterval(1))
        let rows = catalog.update(reader: reader, processes: [first, second], now: t0.addingTimeInterval(1.5))
        XCTAssertEqual(reader.sessionQueries.last, ["/Users/x/nemo", "/Users/x/pulse"])
        XCTAssertEqual(rows.map(\.pid), [10, 9]) // 最新启动在前
    }

    func testCatalogInstanceExitDropsItsRowWithoutAnotherQuery() {
        let reader = FakeOpenCodeReader()
        var catalog = OpenCodeSessionCatalog(refreshInterval: 5)
        let process = opencodeProcess(pid: 9, args: [], startTime: t0)
        _ = catalog.update(reader: reader, processes: [process], now: t0)
        XCTAssertTrue(catalog.update(reader: reader, processes: [], now: t0.addingTimeInterval(1)).isEmpty)
        XCTAssertEqual(reader.sessionQueries.count, 1)
    }

    func testCatalogRereadsConfigOnlyWhenModifiedAndRetriesUnreadableFiles() {
        let reader = FakeOpenCodeReader()
        reader.sessions["/Users/x/pulse"] = [record("ses_1", model: nil)]
        let refA = { (modifiedAt: TimeInterval) in self.configRef("/cfg/a.json", modifiedAt: modifiedAt) }
        reader.configLists["/Users/x/pulse"] = [
            refA(10),
            configRef("/cfg/b.json", modifiedAt: 10),
            configRef("/cfg/global.json", modifiedAt: 3),
        ]
        reader.files["/cfg/a.json"] = Data(#"{"plugin":["x"]}"#.utf8) // 没有 model 键
        // b.json 列得出来、读不了(权限 / 竞态):不算数,落到全局配置。
        reader.files["/cfg/global.json"] = Data(#"{"model":"p/global"}"#.utf8)
        var catalog = OpenCodeSessionCatalog(refreshInterval: 5)
        let process = opencodeProcess(pid: 9, args: [], startTime: t0)

        let first = catalog.update(reader: reader, processes: [process], now: t0)
        XCTAssertEqual(first.first?.model?.displayName, "global")
        XCTAssertEqual(reader.configReads, ["/cfg/a.json", "/cfg/b.json", "/cfg/global.json"])

        // 都没改:a / g 沿用缓存;读不了的 b 不进缓存,下轮再试。
        _ = catalog.update(reader: reader, processes: [process], now: t0.addingTimeInterval(6))
        XCTAssertEqual(reader.configReads, ["/cfg/a.json", "/cfg/b.json", "/cfg/global.json", "/cfg/b.json"])

        // b 这次读到了:它排在 a 之后、g 之前,压过 g;找到就停,g 不再碰。
        reader.files["/cfg/b.json"] = Data(#"{"model":"p/second"}"#.utf8)
        let second = catalog.update(reader: reader, processes: [process], now: t0.addingTimeInterval(12))
        XCTAssertEqual(second.first?.model?.displayName, "second")
        XCTAssertEqual(reader.configReads.last, "/cfg/b.json")

        // a 改了(内容 + 修改时间):重读;它排在 b 前,压过 b。
        reader.files["/cfg/a.json"] = Data(#"{"model":"p/first-v2"}"#.utf8)
        reader.configLists["/Users/x/pulse"] = [
            refA(20),
            configRef("/cfg/b.json", modifiedAt: 10),
            configRef("/cfg/global.json", modifiedAt: 3),
        ]
        let third = catalog.update(reader: reader, processes: [process], now: t0.addingTimeInterval(18))
        XCTAssertEqual(reader.configReads.last, "/cfg/a.json")
        XCTAssertEqual(third.first?.model?.displayName, "first-v2")
    }

    func testCatalogConfigPrecedenceSkipsFilesWithoutAModelKey() {
        let reader = FakeOpenCodeReader()
        reader.configLists["/Users/x/pulse"] = [
            configRef("/cfg/project.json"), configRef("/cfg/project-jsonc.jsonc"), configRef("/cfg/global.json"),
        ]
        reader.files["/cfg/project.json"] = Data(#"{"plugin":["x"]}"#.utf8)
        reader.files["/cfg/project-jsonc.jsonc"] = Data(#"{ "model": "p/from-jsonc", }"#.utf8)
        reader.files["/cfg/global.json"] = Data(#"{"model":"p/global"}"#.utf8)
        var catalog = OpenCodeSessionCatalog()
        let rows = catalog.update(
            reader: reader, processes: [opencodeProcess(pid: 9, args: [], startTime: t0)], now: t0
        )
        XCTAssertEqual(rows.first?.model?.displayName, "from-jsonc")
        XCTAssertEqual(reader.configReads, ["/cfg/project.json", "/cfg/project-jsonc.jsonc"])
    }

    /// 近层配置写了替换语法(`{env:…}`)= 定义了但这里解不出:结果未知,**不往远层回落**
    /// ——否则「近者覆盖远者」被绕过去,界面会显示一个实际没生效的全局模型。
    func testCatalogStopsAtNearerConfigWhoseModelIsUnresolved() {
        let reader = FakeOpenCodeReader()
        reader.configLists["/Users/x/pulse"] = [configRef("/cfg/project.json"), configRef("/cfg/global.json")]
        reader.files["/cfg/project.json"] = Data(#"{"model":"{env:MODEL}"}"#.utf8)
        reader.files["/cfg/global.json"] = Data(#"{"model":"p/global"}"#.utf8)
        var catalog = OpenCodeSessionCatalog()
        let rows = catalog.update(
            reader: reader, processes: [opencodeProcess(pid: 9, args: [], startTime: t0)], now: t0
        )
        XCTAssertNil(rows.first?.model)
        XCTAssertEqual(reader.configReads, ["/cfg/project.json"], "近者已定,全局那份不必读")
    }
}

/// 假读源:按脚本回数据,并记下每次读盘(节流与缓存的断言靠它)。
/// `@unchecked Sendable` 前提:只为满足 `OpenCodeSessionReading` 的 Sendable 约束——
/// `OpenCodeSessionCatalog.update` 是同步的纯值调用,测试里读源只会在调用线程上被调,并无
/// 跨线程共享;三个读方法仍统一在 NSLock 内「写日志 + 读脚本」,是日后真被挪到别的线程
/// 时不出数据竞争的保险。脚本三表(sessions / configLists / files)只在调用前由测试线程写。
private final class FakeOpenCodeReader: OpenCodeSessionReading, @unchecked Sendable {
    /// 目录 → 会话行。
    var sessions: [String: [OpenCodeSessionRecord]] = [:]
    /// 目录 → 配置清单(优先级高者在前)。
    var configLists: [String: [OpenCodeConfigFileRef]] = [:]
    /// 路径 → 内容;缺 = 读不了。
    var files: [String: Data] = [:]
    /// 每次会话查询传的目录表。
    private(set) var sessionQueries: [[String]] = []
    private(set) var configListsRequested: [String] = []
    private(set) var configReads: [String] = []
    private let lock = NSLock()

    func opencodeSessions(in directories: [String]) -> [OpenCodeSessionRecord] {
        lock.lock()
        defer { lock.unlock() }
        sessionQueries.append(directories)
        return directories.flatMap { sessions[$0] ?? [] }
    }

    func opencodeConfigCandidates(cwd: String) -> [OpenCodeConfigFileRef] {
        lock.lock()
        defer { lock.unlock() }
        configListsRequested.append(cwd)
        return configLists[cwd] ?? []
    }

    func opencodeConfigFile(atPath path: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        configReads.append(path)
        return files[path]
    }
}
