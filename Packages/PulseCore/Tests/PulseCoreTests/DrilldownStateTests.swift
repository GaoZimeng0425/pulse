@testable import PulseCore
import XCTest

/// 接缝:DrilldownState(工单 06)——最近一轮采样留下的下钻视图输入(纯值)。
/// 覆盖:进程行的字段映射与既定顺序、新出生 CPU% 按 0 计、详情组装(原始记录 + 面包屑)。
/// 期望值全部为独立字面量。
final class DrilldownStateTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 1000)

    // MARK: 进程行

    /// 行内四要素(进程名/pid/CPU%/内存):保持组的既定顺序(引擎契约:CPU% 降序),
    /// CPU 从最近差分取,内存取物理足迹(活动监视器"内存"列口径)。
    func testRowsCarryNamePIDCPUMemoryInGroupOrder() {
        let group = ProcessGroup(
            id: .project(root: "octok", worktreeName: nil),
            name: "octok-client @ wt",
            processes: [
                RawProcess(
                    pid: 100,
                    parentPID: 12,
                    executablePath: "/Users/x/.rustup/toolchains/stable/bin/rustc",
                    argv: ["rustc"],
                    physicalFootprintBytes: 200_000_000
                ),
                RawProcess(
                    pid: 11,
                    parentPID: 10,
                    executablePath: "/usr/local/bin/node",
                    argv: ["node"],
                    physicalFootprintBytes: 80_000_000
                ),
            ],
            cpuPercent: 95,
            memoryBytes: 280_000_000
        )
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: group.processes),
            lineage: LineageRegistry(),
            processCPU: [
                ProcessCPU(pid: 100, cpuPercent: 90),
                ProcessCPU(pid: 11, cpuPercent: 5),
            ]
        )

        let rows = state.rows(for: group)

        XCTAssertEqual(rows.map(\.pid), [100, 11]) // 组的既定顺序(CPU% 降序)不被打乱
        XCTAssertEqual(rows[0].name, "rustc")
        XCTAssertEqual(rows[0].cpuPercent, 90, accuracy: 0.0001)
        XCTAssertEqual(rows[0].memoryBytes, 200_000_000)
        XCTAssertEqual(rows[1].name, "node")
        XCTAssertEqual(rows[1].cpuPercent, 5, accuracy: 0.0001)
        XCTAssertEqual(rows[1].memoryBytes, 80_000_000)
    }

    /// 新出生进程差分为 nil(无前值)/ 差分表缺条目:行 CPU% 按 0 计——与组聚合同口径。
    func testRowsCountNewbornAndMissingCPUAsZero() {
        let processes = [
            RawProcess(pid: 100, parentPID: 1, executablePath: "/usr/local/bin/node"),
            RawProcess(pid: 101, parentPID: 1, executablePath: "/usr/local/bin/node"),
        ]
        let group = ProcessGroup(
            id: .orphan, name: "g",
            processes: processes, cpuPercent: 0, memoryBytes: 0
        )
        let newborn = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: processes),
            lineage: LineageRegistry(),
            processCPU: [ProcessCPU(pid: 100, cpuPercent: nil)] // 101 连差分条目都没有
        )

        XCTAssertEqual(newborn.rows(for: group).map(\.cpuPercent), [0, 0])
    }

    /// 可执行路径受限的行:名字退用 argv[0] basename;两者皆缺退 "pid N"。
    func testRowNameFallsBackToArgvThenPID() {
        let processes = [
            RawProcess(pid: 30, parentPID: 1, argv: ["vitest", "run"]),
            RawProcess(pid: 31, parentPID: 1),
        ]
        let group = ProcessGroup(
            id: .orphan, name: "g",
            processes: processes, cpuPercent: 0, memoryBytes: 0
        )
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: processes),
            lineage: LineageRegistry(),
            processCPU: []
        )

        XCTAssertEqual(state.rows(for: group).map(\.name), ["vitest", "pid 31"])
    }

    /// 宿主徽标(project-visibility/02):可执行命中容器判定的行携带宿主 bundle 路径
    /// (判定走引擎公开口径);非容器行 nil;组本身就是该宿主(App 组下钻)时省略
    /// ——同组重复无信息量。
    func testRowsCarryHostBundlePathForBundledProcessesExceptOwnHost() {
        let processes = [
            RawProcess(
                pid: 21,
                parentPID: 1,
                executablePath: "/Applications/Zcode.app/Contents/MacOS/Zcode Helper",
                argv: ["Zcode Helper"]
            ),
            RawProcess(
                pid: 11,
                parentPID: 1,
                executablePath: "/usr/local/bin/node",
                argv: ["node"]
            ),
        ]
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: processes),
            lineage: LineageRegistry(),
            processCPU: []
        )

        // 项目组下钻:容器行带宿主,非容器行 nil。
        let projectGroup = ProcessGroup(
            id: .project(root: "/Users/x/work/octok-client", worktreeName: nil),
            name: "octok-client",
            processes: processes, cpuPercent: 0, memoryBytes: 0
        )
        let projectRows = state.rows(for: projectGroup)
        XCTAssertEqual(projectRows[0].hostBundlePath, "/Applications/Zcode.app")
        XCTAssertNil(projectRows[1].hostBundlePath)

        // App 组下钻:宿主即组自身,徽标省略。
        let appGroup = ProcessGroup(
            id: .app(bundlePath: "/Applications/Zcode.app"),
            name: "Zcode",
            processes: [processes[0]], cpuPercent: 0, memoryBytes: 0
        )
        XCTAssertNil(state.rows(for: appGroup)[0].hostBundlePath)
    }

    /// 「由哪个助手拉起」芯片(agent-lineage-badge/01):沿父链能找到助手祖先的行带助手名,
    /// 其余 nil;判定沿快照里的祖先走,祖先不必在组里。
    func testRowsCarryLaunchingAgentAndLeaveOthersBlank() {
        let processes = gateTree() + [
            RawProcess(pid: 70, parentPID: 1, executablePath: "/bin/zsh", argv: ["zsh"]),
        ]
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: processes),
            lineage: LineageRegistry(),
            processCPU: []
        )
        let group = ProcessGroup(
            id: .project(root: "/Users/x/work/octok-client", worktreeName: "wt"),
            name: "octok-client @ wt",
            processes: [processes[2], processes[3], processes[1]],
            cpuPercent: 0, memoryBytes: 0
        )

        let rows = state.rows(for: group)

        XCTAssertEqual(rows.map(\.pid), [100, 70, 11])
        let expected: [String?] = ["ZCode", nil, "ZCode"]
        XCTAssertEqual(rows.map(\.agentName), expected)
    }

    /// 组本身就是那个助手 App 时省略(镜像宿主徽标):Zcode 组里每行都是「ZCode」,不重复;
    /// 别的 App 组、孤儿组里的助手后代照标。
    func testRowsOmitAgentWhenTheGroupItselfIsThatAgentApp() {
        let processes = [
            RawProcess(pid: 10, parentPID: 1, executablePath: "/Applications/Zcode.app/Contents/MacOS/Zcode"),
            RawProcess(
                pid: 21, parentPID: 10,
                executablePath: "/Applications/Zcode.app/Contents/MacOS/Zcode Helper", argv: ["Zcode Helper"]
            ),
            RawProcess(pid: 30, parentPID: 1, executablePath: "/bin/zsh", argv: ["zsh"]),
        ]
        // zsh(30) 由 Zcode 拉起:现父是 launchd,出生记录里父是 10。
        let lineage = LineageRegistry(entries: [
            30: LineageRegistry.Entry(
                parentPID: 10, identity: ProcessIdentity(executablePath: "/bin/zsh", cwd: nil, argv: ["zsh"])
            ),
        ])
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: processes),
            lineage: lineage,
            processCPU: []
        )

        let zcodeGroup = ProcessGroup(
            id: .app(bundlePath: "/Applications/Zcode.app"), name: "Zcode",
            processes: [processes[0], processes[1]], cpuPercent: 0, memoryBytes: 0
        )
        XCTAssertEqual(state.rows(for: zcodeGroup).map(\.agentName), [nil, nil] as [String?])

        let terminalGroup = ProcessGroup(
            id: .app(bundlePath: "/System/Applications/Utilities/Terminal.app"), name: "Terminal",
            processes: [processes[2]], cpuPercent: 0, memoryBytes: 0
        )
        XCTAssertEqual(state.rows(for: terminalGroup).map(\.agentName), ["ZCode"])

        let orphanGroup = ProcessGroup(
            id: .orphan, name: "孤儿进程", processes: [processes[2]], cpuPercent: 0, memoryBytes: 0
        )
        XCTAssertEqual(state.rows(for: orphanGroup).map(\.agentName), ["ZCode"])
    }

    /// 宿主徽标已经点了同一个助手名时不叠第二枚:项目组里的 Zcode Helper 行已有
    /// 「ZCode」宿主徽标,不再出 [ZCode];宿主是别的 App(Xcode)而拉起它的是助手时两者都留。
    func testRowsOmitAgentWhenHostBadgeAlreadyNamesIt() {
        let processes = [
            RawProcess(pid: 10, parentPID: 1, executablePath: "/Applications/Zcode.app/Contents/MacOS/Zcode"),
            RawProcess(
                pid: 21, parentPID: 10,
                executablePath: "/Applications/Zcode.app/Contents/Frameworks/Zcode Helper.app/Contents/MacOS/Zcode Helper",
                argv: ["Zcode Helper"]
            ),
            RawProcess(
                pid: 60, parentPID: 20,
                executablePath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild", argv: ["xcodebuild"]
            ),
            RawProcess(pid: 20, parentPID: 1, executablePath: "/Users/x/.local/bin/claude", argv: ["claude"]),
        ]
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: processes),
            lineage: LineageRegistry(),
            processCPU: []
        )
        let group = ProcessGroup(
            id: .project(root: "/Users/x/work/octok-client", worktreeName: nil),
            name: "octok-client",
            processes: [processes[1], processes[2]], cpuPercent: 0, memoryBytes: 0
        )

        let rows = state.rows(for: group)

        XCTAssertEqual(rows[0].hostBundlePath, "/Applications/Zcode.app")
        XCTAssertNil(rows[0].agentName, "宿主徽标已经写了 ZCode")
        XCTAssertEqual(rows[1].hostBundlePath, "/Applications/Xcode.app")
        XCTAssertEqual(rows[1].agentName, "Claude Code", "宿主是 Xcode、拉起它的是 Claude Code:两者说的是不同的事")
    }

    /// 既有构造点(不传助手名)默认 nil。
    func testRowModelDefaultsToNoAgent() {
        XCTAssertNil(ProcessRowModel(pid: 1, name: "zsh", cpuPercent: 0, memoryBytes: 0).agentName)
    }

    // MARK: 项目行助手汇总(agent-lineage-badge/02)

    /// 助手树:Zcode 拉 node ×2 与自己的 Helper;claude 拉 zsh ×3 与 swift-package;
    /// 还有一个谁也不是拉起的 zsh。
    private func agentTree() -> [RawProcess] {
        [
            RawProcess(pid: 1, parentPID: 0, executablePath: "/sbin/launchd"),
            RawProcess(pid: 10, parentPID: 1, executablePath: "/Applications/Zcode.app/Contents/MacOS/Zcode"),
            RawProcess(pid: 11, parentPID: 10, executablePath: "/usr/local/bin/node", argv: ["node"]),
            RawProcess(pid: 12, parentPID: 10, executablePath: "/usr/local/bin/node", argv: ["node"]),
            RawProcess(
                pid: 21, parentPID: 10,
                executablePath: "/Applications/Zcode.app/Contents/Frameworks/Zcode Helper.app/Contents/MacOS/Zcode Helper",
                argv: ["Zcode Helper"]
            ),
            RawProcess(pid: 20, parentPID: 1, executablePath: "/Users/x/.local/bin/claude", argv: ["claude"]),
            RawProcess(pid: 31, parentPID: 20, executablePath: "/bin/zsh"),
            RawProcess(pid: 32, parentPID: 20, executablePath: "/bin/zsh"),
            RawProcess(pid: 33, parentPID: 20, executablePath: "/usr/bin/swift-package"),
            RawProcess(pid: 34, parentPID: 20, executablePath: "/bin/zsh"),
            RawProcess(pid: 70, parentPID: 1, executablePath: "/bin/zsh"),
        ]
    }

    private func projectGroup(_ processes: [RawProcess]) -> ProcessGroup {
        ProcessGroup(
            id: .project(root: "/Users/x/work/vela", worktreeName: nil),
            name: "Vela", processes: processes, cpuPercent: 0, memoryBytes: 0
        )
    }

    private func byPID(_ pids: [pid_t], in processes: [RawProcess]) -> [RawProcess] {
        pids.compactMap { pid in processes.first { $0.pid == pid } }
    }

    /// 按助手计数,芯片写进程数降序的助手名;计数不看进程行那两条省略——被宿主徽标省掉的
    /// Zcode Helper 在汇总里仍算 ZCode。
    func testAgentSummaryCountsByAgentWithTheBusiestFirst() {
        let tree = agentTree()
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: tree), lineage: LineageRegistry(), processCPU: []
        )
        let group = projectGroup(byPID([31, 32, 33, 34, 11, 21, 70], in: tree))

        let summary = state.agentSummary(for: group)

        XCTAssertEqual(summary?.tallies.map { "\($0.agent)=\($0.processCount)" }, ["Claude Code=4", "ZCode=2"])
        XCTAssertEqual(summary?.totalProcesses, 7)
        XCTAssertEqual(summary?.chipText, "Claude Code · ZCode")
        XCTAssertEqual(summary?.help, "Claude Code 拉起 4 个、ZCode 拉起 2 个,共 7 个进程")
        XCTAssertNil(state.rows(for: group).first { $0.pid == 21 }?.agentName, "行上那枚仍按宿主徽标省略")
    }

    /// 只有一个助手时芯片只写名字。
    func testAgentSummaryNamesTheOnlyAgent() {
        let tree = agentTree()
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: tree), lineage: LineageRegistry(), processCPU: []
        )
        let group = projectGroup(byPID([31, 32, 70], in: tree))

        let summary = state.agentSummary(for: group)

        XCTAssertEqual(summary?.chipText, "Claude Code")
        XCTAssertEqual(summary?.help, "Claude Code 拉起 2 个,共 3 个进程")
    }

    /// 三个及以上助手只写前两个加「等」;同数按名字升序。
    func testAgentSummaryAbbreviatesFromTheThirdAgent() {
        let tree = agentTree() + [
            RawProcess(pid: 40, parentPID: 1, executablePath: "/usr/local/bin/codex", argv: ["codex"]),
            RawProcess(pid: 41, parentPID: 40, executablePath: "/bin/zsh"),
        ]
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: tree), lineage: LineageRegistry(), processCPU: []
        )
        let group = projectGroup(byPID([31, 32, 33, 34, 11, 41], in: tree))

        let summary = state.agentSummary(for: group)

        XCTAssertEqual(
            summary?.tallies.map { "\($0.agent)=\($0.processCount)" },
            ["Claude Code=4", "Codex=1", "ZCode=1"]
        )
        XCTAssertEqual(summary?.chipText, "Claude Code · Codex 等")
    }

    /// 只标项目组:助手 App 组、孤儿组、系统组不标——聚合组里「某个进程是某助手拉起的」
    /// 不代表整组。项目组里没有助手拉起的进程也不标。
    func testAgentSummaryOnlyForProjectGroupsWithAgentProcesses() {
        let tree = agentTree()
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: tree), lineage: LineageRegistry(), processCPU: []
        )
        let zcodeGroup = ProcessGroup(
            id: .app(bundlePath: "/Applications/Zcode.app"), name: "Zcode",
            processes: byPID([10, 21], in: tree), cpuPercent: 0, memoryBytes: 0
        )
        XCTAssertNil(state.agentSummary(for: zcodeGroup))

        let orphanGroup = ProcessGroup(
            id: .orphan, name: "孤儿进程", processes: byPID([31], in: tree), cpuPercent: 0, memoryBytes: 0
        )
        XCTAssertNil(state.agentSummary(for: orphanGroup))

        let systemGroup = ProcessGroup(
            id: .system,
            name: "系统",
            processes: byPID([1], in: tree),
            cpuPercent: 0,
            memoryBytes: 0
        )
        XCTAssertNil(state.agentSummary(for: systemGroup))

        XCTAssertNil(state.agentSummary(for: projectGroup(byPID([70], in: tree))))
    }

    // MARK: 进程详情

    private func gateTree() -> [RawProcess] {
        [
            RawProcess(
                pid: 10, parentPID: 1,
                executablePath: "/Applications/Zcode.app/Contents/MacOS/Zcode"
            ),
            RawProcess(
                pid: 11, parentPID: 10,
                executablePath: "/usr/local/bin/node", argv: ["node", "server.js"],
                cwd: "/Users/x/work/octok-client/.worktrees/wt",
                startTime: now.addingTimeInterval(-25 * 60)
            ),
            RawProcess(
                pid: 100, parentPID: 11,
                executablePath: "/Users/x/.rustup/toolchains/stable/bin/rustc",
                argv: ["rustc", "--crate-name", "octok", "--cap-lints", "allow"],
                cwd: "/Users/x/work/octok-client/.worktrees/wt",
                startTime: now.addingTimeInterval(-40)
            ),
        ]
    }

    /// 详情 = 原始记录(cwd / argv / 启动时刻的来源)+ 面包屑原料(自身在前),
    /// 全部取自构建时那份快照与登记表。
    func testDetailCarriesRawProcessAndParentChainNames() {
        let snapshot = ProcessSnapshot(takenAt: now, processes: gateTree())
        let lineage = LineageRegistry().registeringBirths(in: snapshot)
        let state = DrilldownState(snapshot: snapshot, lineage: lineage, processCPU: [])

        let detail = state.detail(for: 100)

        XCTAssertEqual(detail?.process.pid, 100)
        XCTAssertEqual(detail?.process.cwd, "/Users/x/work/octok-client/.worktrees/wt")
        XCTAssertEqual(detail?.process.argv.first, "rustc")
        XCTAssertEqual(detail?.parentChainNames, ["rustc", "node", "Zcode"])
        XCTAssertEqual(detail?.parentChainText, "rustc ← node ← Zcode")
    }

    /// pid 不在最近采样(下钻期间进程退出):详情为 nil,由 UI 安静收起。
    func testDetailForVanishedPIDReturnsNil() {
        let snapshot = ProcessSnapshot(takenAt: now, processes: gateTree())
        let state = DrilldownState(snapshot: snapshot, lineage: LineageRegistry(), processCPU: [])

        XCTAssertNil(state.detail(for: 999))
    }

    /// 空组(极端空载):行列表为空,不坏 UI。
    func testRowsForEmptyGroupAreEmpty() {
        let group = ProcessGroup(
            id: .system, name: "g",
            processes: [], cpuPercent: 0, memoryBytes: 0
        )
        let state = DrilldownState(
            snapshot: ProcessSnapshot(takenAt: now, processes: []),
            lineage: LineageRegistry(),
            processCPU: []
        )

        XCTAssertTrue(state.rows(for: group).isEmpty)
    }
}
