@testable import PulseCore
import XCTest

// MARK: - 每日消耗卡窗口派生测试(agent-tab/05;夹具日期一律从 now 动态推导)

final class AgentUsageWindowTests: XCTestCase {
    private let calendar = Calendar.current

    /// 距 now N 天的本地日键(与账本行同格式)。
    private func dayKey(_ daysAgo: Int, from now: Date) -> String {
        let start = calendar.startOfDay(for: now)
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: start)!
        return AgentUsageWindow.dayKey(date, calendar: calendar)
    }

    /// 固定时钟的「此刻」:`base` 那天的第 hour 小时整。今日环比按全天等效量算,
    /// 结果随时刻变——这类用例不能拿真实时钟当夹具。
    private func clock(hour: Int, of base: Date) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: calendar.startOfDay(for: base))!
    }

    private func claudeRow(_ ago: Int, _ total: Int, from now: Date) -> AgentDailyUsageRow {
        AgentDailyUsageRow(day: dayKey(ago, from: now), source: .claude, origin: .jsonl, totalTokens: total)
    }

    // MARK: 逐天合计

    func testDayTotalsFillMissingDaysWithZero() {
        let now = Date()
        let rows = [
            AgentDailyUsageRow(day: dayKey(0, from: now), source: .claude, origin: .jsonl, totalTokens: 30),
            AgentDailyUsageRow(day: dayKey(0, from: now), source: .zcode, origin: .db, totalTokens: 10),
            AgentDailyUsageRow(day: dayKey(2, from: now), source: .claude, origin: .jsonl, totalTokens: 50),
        ]
        let totals = AgentUsageWindow.dayTotals(rows: rows, days: 7, calendar: calendar, now: now)
        XCTAssertEqual(totals.count, 7)
        XCTAssertEqual(totals.last?.day, dayKey(0, from: now)) // 旧 → 新,今天殿后
        XCTAssertEqual(totals.last?.total, 40) // 两家同天合计
        XCTAssertEqual(totals[6 - 2].total, 50)
        XCTAssertEqual(totals.filter { $0.total == 0 }.count, 5) // 缺天 0
    }

    /// 每天除合计外还带两家的分量(走势按来源分层用):各算各的,缺天为 0,
    /// 合计恒等于两家之和。
    func testDayTotalsSplitTotalsBySource() {
        let now = Date()
        let rows = [
            AgentDailyUsageRow(day: dayKey(0, from: now), source: .claude, origin: .jsonl, totalTokens: 30),
            AgentDailyUsageRow(day: dayKey(0, from: now), source: .zcode, origin: .db, totalTokens: 10),
            AgentDailyUsageRow(day: dayKey(2, from: now), source: .claude, origin: .jsonl, totalTokens: 50),
        ]
        let totals = AgentUsageWindow.dayTotals(rows: rows, days: 7, calendar: calendar, now: now)
        XCTAssertEqual(totals.last?.claudeTotal, 30)
        XCTAssertEqual(totals.last?.zcodeTotal, 10)
        XCTAssertEqual(totals[6 - 2].claudeTotal, 50)
        XCTAssertEqual(totals[6 - 2].zcodeTotal, 0)
        XCTAssertEqual(totals[6 - 3].claudeTotal, 0) // 缺天
        XCTAssertEqual(totals[6 - 3].zcodeTotal, 0)
        for day in totals {
            XCTAssertEqual(day.total, day.claudeTotal + day.zcodeTotal)
        }
    }

    func testDayTotalsAggregateBucketsAndBackfillDayHasNoBreakdown() {
        let now = Date()
        let rows = [
            AgentDailyUsageRow(
                day: dayKey(0, from: now), source: .claude, origin: .jsonl,
                inputTokens: 100, outputTokens: 50, cacheReadTokens: 400, cacheWriteTokens: 20,
                totalTokens: 570
            ),
            AgentDailyUsageRow(
                day: dayKey(0, from: now), source: .zcode, origin: .db,
                inputTokens: 10, outputTokens: 5, totalTokens: 15
            ),
            // 粗粒度回填天:只有总数,四桶全 0 → 明细不出现。
            AgentDailyUsageRow(day: dayKey(1, from: now), source: .claude, origin: .cache, totalTokens: 800),
        ]
        let totals = AgentUsageWindow.dayTotals(rows: rows, days: 7, calendar: calendar, now: now)
        XCTAssertEqual(
            totals.last?.breakdown,
            AgentTokenBreakdown(input: 110, output: 55, cacheRead: 400, cacheWrite: 20)
        )
        XCTAssertNil(totals[6 - 1].breakdown) // 回填天照旧单行
        XCTAssertNil(totals.first?.breakdown) // 缺天(0)无明细
    }

    // MARK: 主卡数字

    func testFiguresDeltasAndPeak() {
        let base = Date()
        // 窗口 7 天:300,100,50×5 = 650;前窗 7 天:25×7 = 175。
        var rows: [AgentDailyUsageRow] = []
        func add(_ ago: Int, _ total: Int) {
            rows.append(claudeRow(ago, total, from: base))
        }
        add(0, 300)
        add(1, 100)
        for ago in 2 ... 6 {
            add(ago, 50)
        }
        for ago in 7 ... 13 {
            add(ago, 25)
        }

        // 今天已过半天:读数仍是实际值,环比拿全天等效量(300 × 2 = 600)去比昨天。
        let figures = AgentUsageWindow.figures(rows: rows, days: 7, calendar: calendar, now: clock(hour: 12, of: base))
        XCTAssertEqual(figures.todayTotal, 300)
        XCTAssertEqual(figures.todayDelta ?? 0, 5.0, accuracy: 1e-9)
        XCTAssertEqual(figures.windowTotal, 650)
        XCTAssertEqual(figures.windowDelta ?? 0, Double(650 - 175) / 175, accuracy: 1e-9)
        XCTAssertEqual(figures.windowAverage, 92) // 650/7 整除
        XCTAssertEqual(figures.windowPeak, 300)
        XCTAssertEqual(figures.windowDays, 7)
    }

    /// 今天不足 6 小时:按 6 小时下限折算(最多放大 4 倍),不让凌晨的小量虚高。
    func testTodayDeltaUsesSixHourFloor() {
        let oneAM = clock(hour: 1, of: Date())
        let rows = [claudeRow(0, 100, from: oneAM), claudeRow(1, 300, from: oneAM)]
        let figures = AgentUsageWindow.figures(rows: rows, days: 7, calendar: calendar, now: oneAM)
        // 等效量 = 100 × 86400 / 21600 = 400 → (400 - 300) / 300。
        XCTAssertEqual(figures.todayDelta ?? 0, Double(400 - 300) / 300, accuracy: 1e-9)
    }

    /// 同一份数据、同一个时刻:今日环比说「持平」,日历里今天和昨天就必须同档——
    /// 两处是同一个折算规则。
    func testTodayDeltaAndHeatLevelAgreeOnSameData() {
        let noon = clock(hour: 12, of: Date())
        let rows = [claudeRow(1, 200, from: noon), claudeRow(0, 100, from: noon)]
        let figures = AgentUsageWindow.figures(rows: rows, days: 7, calendar: calendar, now: noon)
        XCTAssertEqual(figures.todayDelta ?? 1, 0, accuracy: 1e-9)
        let levels = AgentHeatScale.dayLevels(
            AgentUsageWindow.dayTotals(rows: rows, days: 7, calendar: calendar, now: noon),
            todayElapsed: 12 * 3600
        )
        XCTAssertEqual(levels.last, levels[levels.count - 2])
    }

    /// 昨日 / 前窗无数据:delta nil(无基准,不出 ±∞ 与 0% 假读数)。
    func testFiguresDeltaNilWithoutBaseline() {
        let now = Date()
        let rows = [
            AgentDailyUsageRow(day: dayKey(0, from: now), source: .claude, origin: .jsonl, totalTokens: 300),
        ]
        let figures = AgentUsageWindow.figures(rows: rows, days: 7, calendar: calendar, now: now)
        XCTAssertNil(figures.todayDelta)
        XCTAssertNil(figures.windowDelta)
        XCTAssertEqual(figures.windowPeak, 300)
    }

    // MARK: 项目榜单

    func testProjectsDeriveAllFields() {
        let now = Date()
        let projectRows = [
            AgentProjectUsageRow(
                day: dayKey(0, from: now),
                source: .claude,
                project: "pulse",
                totalTokens: 100,
                requestCount: 10
            ),
            AgentProjectUsageRow(
                day: dayKey(1, from: now),
                source: .zcode,
                project: "pulse",
                totalTokens: 100,
                requestCount: 5
            ),
            AgentProjectUsageRow(
                day: dayKey(0, from: now),
                source: .claude,
                project: "other",
                totalTokens: 50,
                requestCount: 2
            ),
            // 前窗行:不进本窗聚合,但给环比基数。
            AgentProjectUsageRow(
                day: dayKey(8, from: now),
                source: .claude,
                project: "pulse",
                totalTokens: 50,
                requestCount: 1
            ),
        ]
        let modelRows = [
            AgentModelUsageRow(
                day: dayKey(0, from: now),
                source: .claude,
                project: "pulse",
                model: "claude-opus-5-5",
                totalTokens: 60
            ),
            AgentModelUsageRow(
                day: dayKey(1, from: now),
                source: .zcode,
                project: "pulse",
                model: "GLM-5.3",
                totalTokens: 40
            ),
        ]

        let projects = AgentUsageWindow.projects(
            projectRows: projectRows,
            modelRows: modelRows,
            days: 7,
            calendar: calendar,
            now: now,
            liveCounts: ["pulse": 2]
        )
        XCTAssertEqual(projects.map(\.project), ["pulse", "other"]) // 按窗口总量降序

        let pulse = projects[0]
        XCTAssertEqual(pulse.total, 200)
        XCTAssertEqual(pulse.delta ?? 0, 3.0, accuracy: 1e-9) // (200-50)/50
        XCTAssertEqual(pulse.share ?? 0, 0.8, accuracy: 1e-9) // 200/250
        XCTAssertEqual(pulse.activeDays, 2)
        XCTAssertEqual(pulse.requests, 15)
        XCTAssertEqual(pulse.claudeShare, 0.5)
        XCTAssertEqual(pulse.liveSessions, 2)
        XCTAssertEqual(pulse.idleDays, 0) // 今天活跃
        XCTAssertEqual(pulse.models.count, 2)
        XCTAssertEqual(pulse.models.map(\.name), ["claude-opus-5-5", "GLM-5.3"])
        XCTAssertEqual(pulse.models.map(\.share), [0.6, 0.4])

        let other = projects[1]
        XCTAssertNil(other.delta) // 前窗无该项目的行
        XCTAssertEqual(other.liveSessions, 0)
        XCTAssertEqual(other.models.isEmpty, true) // 无模型行(如纯 cache 时代)
    }

    /// 项目最后活跃在 N 天前:idleDays 如实(在跑 > 今天活跃 > 静了 N 天)。
    func testProjectsIdleDays() {
        let now = Date()
        let projectRows = [
            AgentProjectUsageRow(day: dayKey(3, from: now), source: .claude, project: "sage", totalTokens: 10),
        ]
        let projects = AgentUsageWindow.projects(
            projectRows: projectRows,
            modelRows: [],
            days: 7,
            calendar: calendar,
            now: now
        )
        XCTAssertEqual(projects.first?.idleDays, 3)
    }

    // MARK: 模型 top3

    func testTopModelsMergesRestIntoOther() {
        // ≤3 项:原样降序。
        let two = AgentUsageWindow.topModels([(name: "b", total: 30), (name: "a", total: 50)])
        XCTAssertEqual(two.map(\.name), ["a", "b"])
        XCTAssertEqual(two.map(\.share), [0.625, 0.375])

        // >3 项:前二 + 其他(用户拍板 #9)。
        let four = AgentUsageWindow.topModels([
            (name: "a", total: 50), (name: "b", total: 30), (name: "c", total: 15), (name: "d", total: 5),
        ])
        XCTAssertEqual(four.map(\.name), ["a", "b", "其他"])
        XCTAssertEqual(four.map(\.share), [0.5, 0.3, 0.2])

        // 全零:空(不造 0/0)。
        XCTAssertTrue(AgentUsageWindow.topModels([(name: "a", total: 0)]).isEmpty)
    }

    // MARK: 在跑计数(会话快照 → 项目)

    func testLiveProjectCountsFoldWorktreesAndSkipIdleZCode() {
        let claude = ClaudeAgentSessionStatus(
            pid: 101,
            sessionId: "s1",
            projectName: "agent-usage", // basename(退路);cwd 全路径归组优先
            cwd: "/Users/x/pulse/.worktrees/agent-usage",
            status: "busy",
            ageSeconds: 60,
            model: nil,
            contextTokens: nil,
            contextLimit: nil,
            subagentCount: 0
        )
        let activeZCode = ZCodeSessionStatus(
            sessionId: "sess_1",
            workspaceName: "t2",
            activeAgents: 2,
            totalAgents: 3,
            totalTokens: nil,
            updatedAgoSeconds: nil,
            workspaceRoot: "/Users/x/pulse/.worktrees/t2"
        )
        let idleZCode = ZCodeSessionStatus(
            sessionId: "sess_2",
            workspaceName: "pulse",
            activeAgents: 0, // 无活跃 agent:不计在跑
            totalAgents: 1,
            totalTokens: nil,
            updatedAgoSeconds: nil,
            workspaceRoot: "/Users/x/pulse"
        )
        let counts = AgentUsageWindow.liveProjectCounts(
            claudeSessions: [claude],
            zcodeSessions: [activeZCode, idleZCode]
        )
        XCTAssertEqual(counts, ["pulse": 2]) // 两个 worktree 会话都折回主仓名
    }

    func testLiveProjectCountsTakeOpenCodeInstancesOneEach() {
        let opencode = OpenCodeAgentSessionStatus(
            pid: 9, projectName: "agent-opencode", cwd: "/Users/x/pulse/.worktrees/agent-opencode",
            mode: .run, title: nil, agentName: nil, model: nil, ageSeconds: 1, tokens: nil, childSessionCount: 0
        )
        let counts = AgentUsageWindow.liveProjectCounts(
            claudeSessions: [], zcodeSessions: [], opencodeSessions: [opencode]
        )
        XCTAssertEqual(counts, ["pulse": 1]) // worktree 折回主仓,每实例计 1
    }

    // MARK: 模型显示名

    func testModelDisplayNameStripsClaudePrefixes() {
        XCTAssertEqual(AgentUsageWindow.modelDisplayName("claude-opus-5-5"), "opus-5-5")
        XCTAssertEqual(AgentUsageWindow.modelDisplayName("claude/claude-haiku-5-5"), "haiku-5-5")
        XCTAssertEqual(AgentUsageWindow.modelDisplayName("GLM-5.3"), "GLM-5.3")
        XCTAssertEqual(AgentUsageWindow.modelDisplayName("glm-5.2"), "glm-5.2")
    }

    // MARK: 四桶 + 缓存倍率(agent-tab/06,tokscale 对齐)

    func testProjectsBucketsAndCacheMultiplier() {
        let now = Date()
        let projectRows = [
            AgentProjectUsageRow(
                day: dayKey(0, from: now), source: .claude, project: "pulse",
                inputTokens: 30, outputTokens: 70, cacheReadTokens: 900, cacheWriteTokens: 10,
                totalTokens: 1000, requestCount: 4
            ),
            AgentProjectUsageRow(
                day: dayKey(1, from: now), source: .zcode, project: "pulse",
                inputTokens: 10, outputTokens: 10, cacheReadTokens: 100, cacheWriteTokens: 0,
                totalTokens: 120, requestCount: 2
            ),
            // 净 IO 全零(cache-only 形状):倍率 nil,不造 ∞。
            AgentProjectUsageRow(
                day: dayKey(0, from: now), source: .claude, project: "cacheOnly",
                inputTokens: 0, outputTokens: 0, cacheReadTokens: 500, cacheWriteTokens: 0,
                totalTokens: 500
            ),
        ]
        let projects = AgentUsageWindow.projects(
            projectRows: projectRows,
            modelRows: [],
            days: 7,
            calendar: calendar,
            now: now
        )
        let pulse = projects.first { $0.project == "pulse" }
        XCTAssertEqual(pulse?.inputTokens, 40)
        XCTAssertEqual(pulse?.outputTokens, 80)
        XCTAssertEqual(pulse?.cacheReadTokens, 1000)
        XCTAssertEqual(pulse?.cacheWriteTokens, 10)
        // 1000 ÷ (40+80) = 8.33…
        XCTAssertEqual(pulse?.cacheMultiplier ?? 0, 1000.0 / 120, accuracy: 1e-9)
        XCTAssertNil(projects.first { $0.project == "cacheOnly" }?.cacheMultiplier)
    }

    // MARK: 会话数合成(agent-tab/06,现存口径)

    func testSessionCountsFoldSlugAndWorktree() {
        let counts = AgentUsageWindow.sessionCounts(
            claude: [
                "-Users-x-pulse": 5,
                "-Users-x-pulse-.worktrees-lab": 3, // slug 含 worktree 段 → 折主仓
            ],
            zcode: [
                "/Users/x/pulse/.worktrees/t2": 4, // 真路径折叠
                "/Users/x/sage": 7,
            ]
        )
        XCTAssertEqual(counts["pulse"], 5 + 3 + 4) // 两家 worktree 都折回主仓名
        XCTAssertEqual(counts["sage"], 7)
    }

    /// slug 末词对不上账本项目名时唯一尾段归并(octok-client ← client);
    /// 不传 knownProjects 则保留原名(如实多一项)。
    func testSessionCountsMergeSlugTailIntoKnownProject() {
        let claude = ["-Users-aa-Documents-Antalpha-octok-client": 2]
        let merged = AgentUsageWindow.sessionCounts(
            claude: claude,
            zcode: [:],
            knownProjects: ["pulse", "octok-client"]
        )
        XCTAssertEqual(merged["octok-client"], 2)

        let unmerged = AgentUsageWindow.sessionCounts(claude: claude, zcode: [:])
        XCTAssertEqual(unmerged["client"], 2)
    }

    /// 分派回归(2026-11-19 实锤案):agentSessionCounts 必须是协议**正式要求**
    /// ——只放扩展时,`any AgentUsageReading` 调用静态绑定默认空实现,Live 真
    /// 实现上线即死,所有项目会话数恒 0。桩经 `any` 调用必须取到桩值;要求若被
    /// 降回扩展,桩值取不到即失败。未实现该要求的桩仍取默认空值(假实现免改)。
    func testAgentSessionCountsDispatchesThroughExistential() {
        final class CountingReader: AgentUsageReading, @unchecked Sendable {
            func zcodeUsageSamples(sinceStartedAtMs: Int64?) -> (
                samples: [ZCodeUsageSample], legacySchema: Bool
            ) {
                ([], false)
            }

            func claudeFileInventory() -> [ClaudeFileRef] {
                []
            }

            func readClaudeFileIncremental(
                _ file: ClaudeFileRef,
                checkpoint: (offset: UInt64, prefixSha256: Data)?,
                consume: (_ line: String) -> Void
            ) -> ClaudeFileReadOutcome {
                .unchanged
            }

            func claudeStatsCacheData() -> Data? {
                nil
            }

            func agentSessionCounts() -> (claude: [String: Int], zcode: [String: Int]) {
                (["-slug-x": 1], ["/ws/x": 2])
            }
        }

        let reader: any AgentUsageReading = CountingReader()
        let counts = reader.agentSessionCounts()
        XCTAssertEqual(counts.claude["-slug-x"], 1, "经 any 调用必须落到真实现,不是扩展默认空值")
        XCTAssertEqual(counts.zcode["/ws/x"], 2, "经 any 调用必须落到真实现,不是扩展默认空值")

        final class BareReader: AgentUsageReading, @unchecked Sendable {
            func zcodeUsageSamples(sinceStartedAtMs: Int64?) -> (
                samples: [ZCodeUsageSample], legacySchema: Bool
            ) {
                ([], false)
            }

            func claudeFileInventory() -> [ClaudeFileRef] {
                []
            }

            func readClaudeFileIncremental(
                _ file: ClaudeFileRef,
                checkpoint: (offset: UInt64, prefixSha256: Data)?,
                consume: (_ line: String) -> Void
            ) -> ClaudeFileReadOutcome {
                .unchanged
            }

            func claudeStatsCacheData() -> Data? {
                nil
            }
        }

        let bare: any AgentUsageReading = BareReader()
        let empty = bare.agentSessionCounts()
        XCTAssertTrue(empty.claude.isEmpty && empty.zcode.isEmpty, "未实现的桩走扩展默认空值(假实现免改)")
    }
}
