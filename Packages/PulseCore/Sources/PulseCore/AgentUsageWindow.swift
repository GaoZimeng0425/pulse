import Foundation

// MARK: - 消耗页窗口派生(agent-tab/05)

//
// 账本行 → 消耗页的卡数据(纯值,UI 只描不算):主卡的
// 今日/窗口合计/日均 + 环比,项目一条的全派生字段。全部只吃现有
// 数据(环比 = 窗口对比、活跃天数 / 请求数 = 项目轨、在跑 = 会话快照)。

/// 主卡数字(今日两项不随档位,窗口几项随 7/30 联动)。
public struct AgentUsageFigures: Equatable, Sendable {
    /// 今天合计(实际值,不折算)。
    public let todayTotal: Int
    /// (今日全天等效量 - 昨日) / 昨日。今天还没过完,直接拿半天比整天白天几乎
    /// 永远为负,所以先经 `AgentHeatScale.dayEquivalent` 折算(与日历色阶同一个
    /// 规则)。昨为 0 → nil(无基准,UI 显「—」)。
    public let todayDelta: Double?
    /// 窗口(N 天,含今天)合计。
    public let windowTotal: Int
    /// (窗口 - 前窗口) / 前窗口;前窗口为 0 → nil。
    public let windowDelta: Double?
    public let windowAverage: Int
    public let windowPeak: Int
    /// 窗口天数(标签「N 天合计」「日均(N 天)」联动用)。
    public let windowDays: Int
}

/// 模型占比一项(「其他」已在此层合并;share 0…1 相对项目窗口总量)。
public struct AgentModelShare: Equatable, Sendable {
    public let name: String
    public let share: Double

    public init(name: String, share: Double) {
        self.name = name
        self.share = share
    }
}

/// 项目榜单一条(全部字段派生)。
public struct AgentProjectSummary: Equatable, Sendable, Identifiable {
    public let project: String
    public let total: Int
    /// 窗口环比;前窗口该项目为 0 → nil(「—」)。
    public let delta: Double?
    /// 占窗口全部项目的份额(0…1)。
    public let share: Double
    /// 窗口内有消耗的天数。
    public let activeDays: Int
    /// 窗口内请求数合计(request_count)。
    public let requests: Int
    /// 模型占比(降序,≤3 项,剩余并「其他」)。
    public let models: [AgentModelShare]
    /// 来源里 Claude 的份额(0…1;zcode = 1 - claudeShare)。
    public let claudeShare: Double
    /// 会话快照里的在跑数(实时传入,非账本)。
    public let liveSessions: Int
    /// 距最后活跃日的天数(0 = 今天;日粒度账本派不出小时)。
    public let idleDays: Int
    /// 窗口四桶合计(tokscale 对齐行,agent-tab/06;账本五桶现成)。
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int
    /// 缓存倍率 = 缓存读 ÷ 净(输入+输出);分母 0 → nil(tokscale「Cache×」,
    /// 衡量缓存吃掉多少重复读取)。
    public let cacheMultiplier: Double?
    /// 现存会话数(Claude≈近 30 天未删的会话文件 + ZCode 有账以来;扫描现数
    /// 传入,不落库)。
    public let sessions: Int

    public var id: String {
        project
    }
}

/// 四桶明细(输入 / 输出 / 缓存读 / 缓存写;悬停浮层展示,对齐项目明细的五格)。
public struct AgentTokenBreakdown: Equatable, Sendable {
    public let input: Int
    public let output: Int
    public let cacheRead: Int
    public let cacheWrite: Int

    public init(input: Int, output: Int, cacheRead: Int, cacheWrite: Int) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }
}

/// 一天的两家合计(折线 / 热力墙共用)。
public struct AgentDayTotal: Equatable, Sendable {
    public let day: String
    public let total: Int
    /// 两家各自的分量(走势按来源分层用);合计恒等于两者之和。
    public let claudeTotal: Int
    public let zcodeTotal: Int
    /// 四桶合计;粗粒度回填(origin=.cache)的天只有 total,四桶全 0。
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWriteTokens: Int

    public init(
        day: String,
        total: Int,
        claudeTotal: Int = 0,
        zcodeTotal: Int = 0,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0
    ) {
        self.day = day
        self.total = total
        self.claudeTotal = claudeTotal
        self.zcodeTotal = zcodeTotal
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
    }

    /// 两家分量;合计 = `total`。
    public var sourceSplit: AgentSourceSplit {
        AgentSourceSplit(claude: claudeTotal, zcode: zcodeTotal)
    }

    /// 四桶明细;分项缺失(只有总数的回填天)→ nil,浮层照旧单行。
    public var breakdown: AgentTokenBreakdown? {
        inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens > 0
            ? AgentTokenBreakdown(
                input: inputTokens, output: outputTokens,
                cacheRead: cacheReadTokens, cacheWrite: cacheWriteTokens
            )
            : nil
    }
}

/// 两家各自的用量(走势分层与浮层用)。
public struct AgentSourceSplit: Equatable, Sendable {
    public let claude: Int
    public let zcode: Int

    public init(claude: Int, zcode: Int) {
        self.claude = claude
        self.zcode = zcode
    }
}

/// 账本行 → 卡数据(全部纯函数)。
public enum AgentUsageWindow {
    /// 按来源累计两家各自的用量(逐天合计与项目累计共用)。
    private struct SourceSum {
        var claude = 0
        var zcode = 0

        mutating func add(_ tokens: Int, from source: AgentUsageSource) {
            switch source {
            case .claude: claude += tokens
            case .zcode: zcode += tokens
            }
        }
    }

    /// dayTotals 的按天累计(两家分量 + 总额 + 四桶)。
    private struct DaySum {
        var sources = SourceSum()
        var total = 0
        var input = 0
        var output = 0
        var cacheRead = 0
        var cacheWrite = 0

        mutating func add(_ row: AgentDailyUsageRow) {
            total += row.totalTokens
            sources.add(row.totalTokens, from: row.source)
            input += row.inputTokens
            output += row.outputTokens
            cacheRead += row.cacheReadTokens
            cacheWrite += row.cacheWriteTokens
        }
    }

    // MARK: 逐天合计

    /// 近 `days` 天(含今天)逐天两家合计,旧 → 新;账本无行的天 = 0(当日无记录,不猜)。
    public static func dayTotals(
        rows: [AgentDailyUsageRow],
        days: Int,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [AgentDayTotal] {
        var byDay: [String: DaySum] = [:]
        for row in rows where row.totalTokens > 0 {
            byDay[row.day, default: DaySum()].add(row)
        }
        let today = calendar.startOfDay(for: now)
        return (0 ..< days).reversed().compactMap { ago in
            calendar.date(byAdding: .day, value: -ago, to: today).map { date in
                let key = dayKey(date, calendar: calendar)
                let sum = byDay[key] ?? DaySum()
                return AgentDayTotal(
                    day: key, total: sum.total,
                    claudeTotal: sum.sources.claude, zcodeTotal: sum.sources.zcode,
                    inputTokens: sum.input, outputTokens: sum.output,
                    cacheReadTokens: sum.cacheRead, cacheWriteTokens: sum.cacheWrite
                )
            }
        }
    }

    // MARK: 主卡数字

    /// 近 `days` 天(含今天)主卡数字。
    public static func figures(
        rows: [AgentDailyUsageRow],
        days: Int,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> AgentUsageFigures {
        var byDay: [String: Int] = [:]
        for row in rows where row.totalTokens > 0 {
            byDay[row.day, default: 0] += row.totalTokens
        }

        let today = calendar.startOfDay(for: now)
        func key(daysAgo: Int) -> String? {
            calendar.date(byAdding: .day, value: -daysAgo, to: today)
                .map { dayKey($0, calendar: calendar) }
        }
        func windowTotal(firstDaysAgo: Int) -> Int {
            (firstDaysAgo ..< firstDaysAgo + days).reduce(0) { sum, ago in
                sum + (key(daysAgo: ago).flatMap { byDay[$0] } ?? 0)
            }
        }

        let todayTotal = key(daysAgo: 0).flatMap { byDay[$0] } ?? 0
        let yesterdayTotal = key(daysAgo: 1).flatMap { byDay[$0] } ?? 0
        let windowSum = windowTotal(firstDaysAgo: 0)
        let previousSum = windowTotal(firstDaysAgo: days)

        var peak = 0
        for ago in 0 ..< days {
            peak = max(peak, key(daysAgo: ago).flatMap { byDay[$0] } ?? 0)
        }

        // 今天还没过完:环比拿全天等效量去比昨天(与日历色阶同一个折算规则),不然
        // 白天几乎永远是负的;读数 todayTotal 仍是实际值。
        let todayEquivalent = AgentHeatScale.dayEquivalent(
            ofToday: Double(todayTotal),
            todayElapsed: now.timeIntervalSince(today)
        )

        return AgentUsageFigures(
            todayTotal: todayTotal,
            todayDelta: changeRatio(current: Int(todayEquivalent.rounded()), previous: yesterdayTotal),
            windowTotal: windowSum,
            windowDelta: changeRatio(current: windowSum, previous: previousSum),
            windowAverage: days > 0 ? windowSum / days : 0,
            windowPeak: peak,
            windowDays: days
        )
    }

    /// (current - previous) / previous;previous ≤ 0 → nil(无基准)。
    public static func changeRatio(current: Int, previous: Int) -> Double? {
        guard previous > 0 else { return nil }
        return Double(current - previous) / Double(previous)
    }

    // MARK: 项目榜单

    /// 近 `days` 天项目榜单数据(按窗口总量降序)。
    public static func projects(
        projectRows: [AgentProjectUsageRow],
        modelRows: [AgentModelUsageRow],
        days: Int,
        calendar: Calendar = .current,
        now: Date = Date(),
        liveCounts: [String: Int] = [:],
        sessionCounts: [String: Int] = [:]
    ) -> [AgentProjectSummary] {
        let today = calendar.startOfDay(for: now)
        func keys(firstDaysAgo: Int) -> Set<String> {
            Set(
                (firstDaysAgo ..< firstDaysAgo + days).compactMap { ago in
                    calendar.date(byAdding: .day, value: -ago, to: today)
                        .map { dayKey($0, calendar: calendar) }
                }
            )
        }
        let windowKeys = keys(firstDaysAgo: 0)
        let previousKeys = keys(firstDaysAgo: days)

        struct ProjectAggregate {
            var total = 0
            var requests = 0
            var sources = SourceSum()
            var activeDays: Set<String> = []
            var lastActiveDaysAgo = Int.max
            // 四桶窗口合计(agent-tab/06,tokscale 对齐行)。
            var input = 0
            var output = 0
            var cacheRead = 0
            var cacheWrite = 0
        }
        var byProject: [String: ProjectAggregate] = [:]
        for row in projectRows
            where windowKeys.contains(row.day) && row.totalTokens > 0 {
            var aggregate = byProject[row.project] ?? ProjectAggregate()
            aggregate.total += row.totalTokens
            aggregate.requests += row.requestCount
            aggregate.input += row.inputTokens
            aggregate.output += row.outputTokens
            aggregate.cacheRead += row.cacheReadTokens
            aggregate.cacheWrite += row.cacheWriteTokens
            aggregate.sources.add(row.totalTokens, from: row.source)
            aggregate.activeDays.insert(row.day)
            aggregate.lastActiveDaysAgo = min(
                aggregate.lastActiveDaysAgo,
                daysAgo(of: row.day, from: today, calendar: calendar) ?? .max
            )
            byProject[row.project] = aggregate
        }

        var previousTotals: [String: Int] = [:]
        for row in projectRows
            where previousKeys.contains(row.day) && row.totalTokens > 0 {
            previousTotals[row.project, default: 0] += row.totalTokens
        }

        var modelTotals: [String: [String: Int]] = [:]
        for row in modelRows
            where windowKeys.contains(row.day) && row.totalTokens > 0 {
            modelTotals[row.project, default: [:]][row.model, default: 0] += row.totalTokens
        }

        let grandTotal = byProject.values.reduce(0) { $0 + $1.total }
        return byProject
            .map { project, aggregate -> AgentProjectSummary in
                let shares = (modelTotals[project] ?? [:])
                    .map { (name: $0.key, total: $0.value) }
                // 缓存倍率:缓存读 ÷ 净(输入+输出);净读写为零 → nil(不造 ∞)。
                let netIO = aggregate.input + aggregate.output
                let cacheMultiplier = netIO > 0
                    ? Double(aggregate.cacheRead) / Double(netIO)
                    : nil
                return AgentProjectSummary(
                    project: project,
                    total: aggregate.total,
                    delta: changeRatio(
                        current: aggregate.total,
                        previous: previousTotals[project] ?? 0
                    ),
                    share: grandTotal > 0 ? Double(aggregate.total) / Double(grandTotal) : 0,
                    activeDays: aggregate.activeDays.count,
                    requests: aggregate.requests,
                    models: topModels(shares),
                    claudeShare: aggregate.total > 0
                        ? Double(aggregate.sources.claude) / Double(aggregate.total)
                        : 0,
                    liveSessions: liveCounts[project] ?? 0,
                    idleDays: aggregate.lastActiveDaysAgo == .max
                        ? days
                        : aggregate.lastActiveDaysAgo,
                    inputTokens: aggregate.input,
                    outputTokens: aggregate.output,
                    cacheReadTokens: aggregate.cacheRead,
                    cacheWriteTokens: aggregate.cacheWrite,
                    cacheMultiplier: cacheMultiplier,
                    sessions: sessionCounts[project] ?? 0
                )
            }
            .sorted { $0.total > $1.total }
    }

    // MARK: 会话数(现存,不落库)

    /// 归组键计数 → 项目会话数合计:Claude 键 = projects 子目录 slug(slug 反解,
    /// 含 - 项目名取末词的限制依旧);ZCode 键 = workspace 真路径(worktree 折叠)。
    /// 口径 = 现存(Claude 30 天滚动删 / ZCode 被 purge 的数不到),如实不追历史。
    /// `knownProjects` = 账本项目名集合(cwd 归组保真):slug 末词对不上但唯一
    /// 尾段命中已知项目时归并(octok-client ← client),防会话数因两套归组口径
    /// miss;零/多命中保留原名(如实多一项,不虚并)。
    public static func sessionCounts(
        claude: [String: Int],
        zcode: [String: Int],
        knownProjects: Set<String> = []
    ) -> [String: Int] {
        func resolve(_ name: String) -> String {
            if knownProjects.contains(name) {
                return name
            }
            let suffixMatches = knownProjects.filter { $0.hasSuffix("-\(name)") }
            return suffixMatches.count == 1 ? suffixMatches.first! : name
        }
        var counts: [String: Int] = [:]
        for (slug, count) in claude {
            if let project = AgentWorkspaceResolution.projectName(fromSlug: slug) {
                counts[resolve(project), default: 0] += count
            }
        }
        for (workspace, count) in zcode {
            if let project = AgentWorkspaceResolution.projectName(fromPath: workspace) {
                counts[resolve(project), default: 0] += count
            }
        }
        return counts
    }

    /// 模型 top3:按量降序,≤3 项原样;>3 项取前二 + 剩余并「其他」
    /// (用户拍板 #9;share 相对项目窗口总量)。
    public static func topModels(_ shares: [(name: String, total: Int)]) -> [AgentModelShare] {
        let sorted = shares.sorted { $0.total > $1.total }
        let grand = sorted.reduce(0) { $0 + $1.total }
        guard grand > 0 else { return [] }

        if sorted.count <= 3 {
            return sorted.map { AgentModelShare(name: $0.name, share: Double($0.total) / Double(grand)) }
        }
        let rest = sorted.dropFirst(2).reduce(0) { $0 + $1.total }
        return [
            sorted[0], sorted[1], (name: "其他", total: rest),
        ].map { AgentModelShare(name: $0.name, share: Double($0.total) / Double(grand)) }
    }

    // MARK: 在跑计数(会话快照 → 项目)

    /// 会话快照 → 项目在跑数(Claude 实例本就按 pid 存活过滤,每实例计 1;
    /// ZCode 会话按活跃 agent 数 > 0 计 1;OpenCode 实例每实例计 1)。项目名与账本同法
    /// worktree 归组。
    public static func liveProjectCounts(
        claudeSessions: [ClaudeAgentSessionStatus],
        zcodeSessions: [ZCodeSessionStatus],
        opencodeSessions: [OpenCodeAgentSessionStatus] = []
    ) -> [String: Int] {
        var counts: [String: Int] = [:]
        for session in claudeSessions {
            let project = AgentWorkspaceResolution.projectName(fromPath: session.cwd)
                ?? session.projectName
            counts[project, default: 0] += 1
        }
        for session in zcodeSessions where session.activeAgents > 0 {
            let project = session.workspaceRoot.flatMap(AgentWorkspaceResolution.projectName(fromPath:))
                ?? session.workspaceName
            if let project, !project.isEmpty {
                counts[project, default: 0] += 1
            }
        }
        for session in opencodeSessions {
            let project = AgentWorkspaceResolution.projectName(fromPath: session.cwd)
                ?? session.projectName
            counts[project, default: 0] += 1
        }
        return counts
    }

    // MARK: 显示名

    /// 模型显示名:剥 "claude/" 与 "claude-" 前缀(claude-opus-5-5 → opus-5-5),
    /// 其余原样透传(GLM-5.3 大小写保真)。
    public static func modelDisplayName(_ model: String) -> String {
        var name = model
        if name.hasPrefix("claude/") {
            name.removeFirst("claude/".count)
        }
        if name.hasPrefix("claude-") {
            name.removeFirst("claude-".count)
        }
        return name
    }

    /// 日键(yyyy-MM-dd;毫秒免 DateFormatter,与账本行同格式)。
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// 日键 → 距 today 的天数(越今为 0;非同月格式解析失败 → nil)。
    private static func daysAgo(of dayKey: String, from today: Date, calendar: Calendar) -> Int? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        guard let date = calendar.date(from: components) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day
    }
}
