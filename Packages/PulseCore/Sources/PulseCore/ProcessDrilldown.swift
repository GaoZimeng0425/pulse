import Foundation

// MARK: - 下钻状态(工单 06):最近一轮采样留给下钻 UI 的只读输入

/// 下钻状态:一次采样落地时由 SystemMonitor 构建、之后只读。
/// 组卡展开 / 进程详情全部从这里取数——**下钻绝不触发额外采集**(spec),
/// 展开只是读最近一轮采样的既有数据。
public struct DrilldownState: Equatable, Sendable {
    /// 最近一张快照:活链父进程与进程原始记录(cwd / argv / 启动时刻)的来源。
    public let snapshot: ProcessSnapshot
    /// 截至最近一轮采样累计的出生登记表:断链面包屑的来源。
    public let lineage: LineageRegistry
    /// 最近差分的进程 CPU%(单核 100% 口径);新出生(nil)与缺条目按 0 计——
    /// 与组 CPU 聚合同口径。
    private let cpuPercentByPID: [pid_t: Double]

    public init(snapshot: ProcessSnapshot, lineage: LineageRegistry, processCPU: [ProcessCPU]) {
        self.snapshot = snapshot
        self.lineage = lineage
        cpuPercentByPID = processCPU.cpuPercentByPID
    }

    /// 组内进程行(展开列表):保持组的既定顺序(引擎契约:进程 CPU% 降序、次键 pid 升序)。
    /// 宿主徽标(project-visibility/02):可执行命中 `.app` 容器判定(引擎公开口径,
    /// 判定只有这一份)的行携带宿主 bundle 路径——项目组里能看出"是哪个应用在干活";
    /// 组本身就是该宿主时省略(同组重复无信息量)。
    /// 助手芯片(agent-lineage-badge/01):沿父链找得到 AI 助手祖先的行带助手名
    /// (`AgentAncestryQuery`);组本身就是那个助手 App、或宿主徽标已经点了同一个
    /// 助手时同样省略。只在展开的组上现算——同组进程多共享祖先,逐 pid 的结论记在
    /// 本地表里,不重复上行。
    public func rows(for group: ProcessGroup) -> [ProcessRowModel] {
        var agentMemo: [pid_t: String?] = [:]
        let ownAgent = group.category == .app ? AgentNameTable.agent(for: group.name) : nil
        return group.processes.map { process in
            let host = GroupingEngine.appContainerPrefix(process.executablePath)?.prefix
            let shownHost = host != group.bundlePath ? host : nil
            let agent = AgentAncestryQuery.nearestAgentName(
                for: process.pid, in: snapshot, lineage: lineage, memo: &agentMemo
            )
            return ProcessRowModel(
                pid: process.pid,
                name: PulseFormat.processName(
                    executablePath: process.executablePath,
                    argv: process.argv,
                    pid: process.pid
                ),
                cpuPercent: cpuPercentByPID[process.pid] ?? 0,
                memoryBytes: process.physicalFootprintBytes,
                hostBundlePath: shownHost,
                // 宿主徽标已经点了同一个助手(项目组里的 Zcode Helper 行)时不叠第二枚。
                agentName: agent != ownAgent && agent != shownHost.flatMap(hostDirectoryAgent) ? agent : nil
            )
        }
    }

    /// 项目行名称后的助手芯片(agent-lineage-badge/02):组内进程按「沿父链找到的最近助手」
    /// 计数。只对项目组算——孤儿 / 后台服务是跨来源的聚合,「其中某个进程是某助手拉起的」
    /// 不代表整组;App 组本身就是那个 App。计数**不做** `rows(for:)` 的两条省略:汇总答的是
    /// 「组里多少进程出自这个助手」,被宿主徽标省掉的 Zcode Helper 也算。
    public func agentSummary(for group: ProcessGroup) -> GroupAgentSummary? {
        guard group.category == .project else { return nil }
        var agentMemo: [pid_t: String?] = [:]
        var counts: [String: Int] = [:]
        for process in group.processes {
            guard let agent = AgentAncestryQuery.nearestAgentName(
                for: process.pid, in: snapshot, lineage: lineage, memo: &agentMemo
            ) else { continue }
            counts[agent, default: 0] += 1
        }
        return GroupAgentSummary(counts: counts, totalProcesses: group.processes.count)
    }

    /// 宿主目录名(去 .app)对应的助手名:视图的宿主徽标写的就是这个名字(CFBundleName
    /// 读不到时回落目录名,与 App 组命名同口径);核心包读不到 CFBundleName,按目录名判。
    private func hostDirectoryAgent(_ bundlePath: String) -> String? {
        let directoryName = String(bundlePath.split(separator: "/").last ?? Substring(bundlePath))
        let name = directoryName.hasSuffix(".app") ? String(directoryName.dropLast(4)) : directoryName
        return AgentNameTable.agent(for: name)
    }

    /// 进程详情(点进程行后的展开块):原始记录 + 父链面包屑。
    /// pid 已不在最近采样(下钻期间退出)→ nil,由 UI 安静收起。
    public func detail(for pid: pid_t) -> ProcessDetailModel? {
        guard let process = snapshot.processes.first(where: { $0.pid == pid }) else {
            return nil
        }
        return ProcessDetailModel(
            process: process,
            parentChainNames: ParentChainQuery.breadcrumbNames(
                for: pid,
                in: snapshot,
                lineage: lineage
            )
        )
    }
}

// MARK: - 视图模型

/// 进程行视图模型:名字 / pid / CPU% / 内存 + 可选宿主徽标 + 可选助手名——展开列表的行内要素。
public struct ProcessRowModel: Equatable, Sendable, Identifiable {
    public let pid: pid_t
    public let name: String
    /// 单核 100% 口径(可超 100),与组 CPU% 同源差分。
    public let cpuPercent: Double
    /// 物理足迹字节(活动监视器"内存"列口径)。
    public let memoryBytes: UInt64
    /// 宿主 App 的 bundle 目录(project-visibility/02):可执行命中容器判定时非 nil,
    /// UI 画宿主小图标 + 名;组即该宿主时已由 rows(for:) 置 nil(同组重复无信息量)。
    public let hostBundlePath: String?
    /// 拉起它的 AI 助手名(agent-lineage-badge/01):沿父链找得到助手祖先时非 nil,
    /// UI 画一枚灰色芯片;组本身就是那个助手 App 时已由 rows(for:) 置 nil。
    public let agentName: String?

    public var id: pid_t {
        pid
    }

    public init(
        pid: pid_t,
        name: String,
        cpuPercent: Double,
        memoryBytes: UInt64,
        hostBundlePath: String? = nil,
        agentName: String? = nil
    ) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.hostBundlePath = hostBundlePath
        self.agentName = agentName
    }
}

/// 项目组的助手汇总(agent-lineage-badge/02):组内进程按拉起它们的 AI 助手计数,
/// 供项目行名称后的芯片与悬停说明取文案。
public struct GroupAgentSummary: Equatable, Sendable {
    public struct Tally: Equatable, Sendable {
        public let agent: String
        public let processCount: Int

        public init(agent: String, processCount: Int) {
            self.agent = agent
            self.processCount = processCount
        }
    }

    /// 按进程数降序、同数按名字升序。
    public let tallies: [Tally]
    /// 组内进程总数(含不是助手拉起的)。
    public let totalProcesses: Int

    /// `counts` 为空(组里没有助手拉起的进程)→ nil:没有芯片可画。
    public init?(counts: [String: Int], totalProcesses: Int) {
        self.totalProcesses = totalProcesses
        tallies = counts
            .map { Tally(agent: $0.key, processCount: $0.value) }
            .sorted { $0.processCount != $1.processCount ? $0.processCount > $1.processCount : $0.agent < $1.agent }
        guard !tallies.isEmpty else { return nil }
    }

    /// 芯片文案:一个助手写名字,两个用「·」连,三个及以上只写前两个加「等」——行宽有限,
    /// 名单放悬停说明。
    public var chipText: String {
        switch tallies.count {
        case 1: tallies[0].agent
        case 2: "\(tallies[0].agent) · \(tallies[1].agent)"
        default: "\(tallies[0].agent) · \(tallies[1].agent) 等"
        }
    }

    /// 悬停说明:「Claude Code 拉起 4 个、ZCode 拉起 2 个,共 7 个进程」。
    public var help: String {
        let parts = tallies.map { "\($0.agent) 拉起 \($0.processCount) 个" }
        return "\(parts.joined(separator: "、")),共 \(totalProcesses) 个进程"
    }
}

/// 进程详情视图模型:原始记录 + 父链面包屑原料。
public struct ProcessDetailModel: Equatable, Sendable {
    /// cwd / 完整 argv / 启动时刻的直接来源。
    public let process: RawProcess
    /// 父链显示名,自身在前、有归属的祖先殿后("rustc ← cargo ← node ← Zcode" 的原料)。
    public let parentChainNames: [String]

    /// 面包屑一行文案:名与名之间以 " ← " 连接。
    public var parentChainText: String {
        parentChainNames.joined(separator: " ← ")
    }

    public init(process: RawProcess, parentChainNames: [String]) {
        self.process = process
        self.parentChainNames = parentChainNames
    }
}
