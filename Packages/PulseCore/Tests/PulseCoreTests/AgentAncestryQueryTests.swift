@testable import PulseCore
import XCTest

/// 「由哪个 AI 助手拉起」(agent-lineage-badge/01):合成进程树驱动的纯查询——从进程
/// 自身沿父链向上,第一个名字命中识别表的即所属助手。上行口径与父链面包屑
/// (ParentChainQuery)一致:活链优先,链断 / 重挂 launchd 时按出生登记续走。
/// 期望值全部为独立字面量。
final class AgentAncestryQueryTests: XCTestCase {
    // MARK: 夹具:验收锚点门禁树 + 助手嵌套

    private func launchd() -> RawProcess {
        RawProcess(pid: 1, parentPID: 0, executablePath: "/sbin/launchd")
    }

    private func zcode() -> RawProcess {
        RawProcess(
            pid: 10,
            parentPID: 1,
            executablePath: "/Applications/Zcode.app/Contents/MacOS/Zcode"
        )
    }

    private func node() -> RawProcess {
        RawProcess(
            pid: 11,
            parentPID: 10,
            executablePath: "/usr/local/bin/node",
            argv: ["node", "server.js"]
        )
    }

    private func cargo() -> RawProcess {
        RawProcess(
            pid: 12,
            parentPID: 11,
            executablePath: "/Users/x/.cargo/bin/cargo",
            argv: ["cargo", "test"]
        )
    }

    private func rustc() -> RawProcess {
        RawProcess(
            pid: 100,
            parentPID: 12,
            executablePath: "/Users/x/.rustup/toolchains/stable/bin/rustc",
            argv: ["rustc", "--crate-name", "octok"]
        )
    }

    /// 助手套助手:claude 由 zcode 拉起,zsh 又由 claude 拉起。
    private func claudeUnderZcode() -> RawProcess {
        RawProcess(
            pid: 20,
            parentPID: 10,
            executablePath: "/Users/x/.local/bin/claude",
            argv: ["claude"]
        )
    }

    private func zsh(parentPID: pid_t) -> RawProcess {
        RawProcess(pid: 30, parentPID: parentPID, executablePath: "/bin/zsh")
    }

    private func snapshot(_ processes: [RawProcess]) -> ProcessSnapshot {
        ProcessSnapshot(takenAt: Date(timeIntervalSinceReferenceDate: 1000), processes: processes)
    }

    /// 历史快照逐轮登记出的出生表:与采样管线同构。
    private func lineage(after snapshots: [ProcessSnapshot]) -> LineageRegistry {
        snapshots.reduce(LineageRegistry()) { $0.registeringBirths(in: $1) }
    }

    private func agent(
        for pid: pid_t, snapshot: ProcessSnapshot, lineage: LineageRegistry = LineageRegistry()
    ) -> String? {
        AgentAncestryQuery.nearestAgentName(for: pid, in: snapshot, lineage: lineage)
    }

    // MARK: 活链

    /// 助手进程自己名字命中:标自己(行上写明它就是哪个助手)。
    func testAgentProcessItselfIsLabelled() {
        let current = snapshot([launchd(), zcode(), claudeUnderZcode()])
        XCTAssertEqual(agent(for: 20, snapshot: current), "Claude Code")
    }

    /// 全树存活:rustc 一路向上到 bundle 祖先 Zcode 才命中。
    func testWalksUpToTheAgentAncestor() {
        let current = snapshot([launchd(), zcode(), node(), cargo(), rustc()])
        XCTAssertEqual(agent(for: 100, snapshot: current), "ZCode")
        XCTAssertEqual(agent(for: 12, snapshot: current), "ZCode")
        XCTAssertEqual(agent(for: 11, snapshot: current), "ZCode")
    }

    /// 助手套助手取近者:zsh ← claude ← zcode 标 Claude Code(claude 才是直接拉起它的)。
    func testNearestWinsWhenAgentsNest() {
        let current = snapshot([launchd(), zcode(), claudeUnderZcode(), zsh(parentPID: 20)])
        XCTAssertEqual(agent(for: 30, snapshot: current), "Claude Code")
        XCTAssertEqual(agent(for: 20, snapshot: current), "Claude Code")
    }

    /// 整棵树长在一个不是助手的 App 下(Terminal 之上是 launchd):不标。
    func testTreeRootedAtNonAgentAppIsNotLabelled() {
        let terminal = RawProcess(
            pid: 40, parentPID: 1, executablePath: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
        )
        let current = snapshot([launchd(), terminal, zsh(parentPID: 40)])
        XCTAssertNil(agent(for: 30, snapshot: current))
    }

    /// 可执行本身在 .app 容器里(Xcode 工具链)、拉起它的助手在更上一层:照样标——
    /// 不照面包屑的规则在宿主处停。它的子进程(clang)同样标到。
    func testToolInsideAppBundleIsLabelledByItsLauncher() {
        let xcodebuild = RawProcess(
            pid: 60, parentPID: 20,
            executablePath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild", argv: ["xcodebuild"]
        )
        let clang = RawProcess(
            pid: 61, parentPID: 60,
            executablePath: "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang",
            argv: ["clang", "-c", "main.c"]
        )
        let current = snapshot([launchd(), zcode(), claudeUnderZcode(), xcodebuild, clang])
        XCTAssertEqual(agent(for: 60, snapshot: current), "Claude Code")
        XCTAssertEqual(agent(for: 61, snapshot: current), "Claude Code")
    }

    /// 出生即在 launchd 之下、自身不是助手:不标。
    func testProcessBornUnderLaunchdIsNotLabelled() {
        let current = snapshot([launchd(), zsh(parentPID: 1)])
        XCTAssertNil(agent(for: 30, snapshot: current))
    }

    // MARK: 链断续走(出生登记)

    /// 重挂 launchd:node 已死,java 现父是 launchd,但出生登记里它的父是 node、node 的父
    /// 是 Zcode——按登记续走仍能标出。
    func testReparentedProcessFollowsBirthRecordsToTheAgent() {
        let java = RawProcess(
            pid: 50, parentPID: 11, executablePath: "/opt/homebrew/bin/java", argv: ["java"]
        )
        let earlier = snapshot([launchd(), zcode(), node(), java])
        let current = snapshot([
            launchd(),
            RawProcess(pid: 50, parentPID: 1, executablePath: "/opt/homebrew/bin/java", argv: ["java"]),
        ])
        let registry = lineage(after: [earlier, current])

        XCTAssertEqual(agent(for: 50, snapshot: current, lineage: registry), "ZCode")
    }

    /// 登记链也断(父从未被登记也不在快照):不标,不臆造。
    func testChainWithoutUsableRecordsIsNotLabelled() {
        let current = snapshot([
            launchd(),
            RawProcess(pid: 50, parentPID: 1, executablePath: "/opt/homebrew/bin/java"),
        ])
        XCTAssertNil(agent(for: 50, snapshot: current, lineage: LineageRegistry()), "没有登记")

        let orphanRecord = LineageRegistry(entries: [
            50: LineageRegistry.Entry(parentPID: 999, identity: ProcessIdentity(
                executablePath: "/opt/homebrew/bin/java", cwd: nil, argv: []
            )),
        ])
        XCTAssertNil(agent(for: 50, snapshot: current, lineage: orphanRecord), "父 999 无记录")
    }

    // MARK: 记忆化

    /// 带记忆化逐 pid 查,与各自单查结论相同(含走出生登记续链的、与无助手祖先的);
    /// 已退出、只在登记表里的祖先单独来查仍是 nil,不被记忆表替它编出结论。
    func testMemoizedBatchMatchesIndividualQueries() {
        let java = RawProcess(
            pid: 50, parentPID: 11, executablePath: "/opt/homebrew/bin/java", argv: ["java"]
        )
        let earlier = snapshot([launchd(), zcode(), node(), cargo(), rustc(), java])
        // 现在 cargo(12)已死:rustc 与 java 都被重挂到 launchd,靠登记链经 12 回到 node。
        let current = snapshot([
            launchd(), zcode(), node(),
            RawProcess(
                pid: 100, parentPID: 1,
                executablePath: "/Users/x/.rustup/toolchains/stable/bin/rustc", argv: ["rustc"]
            ),
            RawProcess(pid: 50, parentPID: 1, executablePath: "/opt/homebrew/bin/java", argv: ["java"]),
            zsh(parentPID: 1),
        ])
        let registry = lineage(after: [earlier, current])
        var memo: [pid_t: String?] = [:]

        for pid in [100, 50, 30, 11, 50, 12, 30] as [pid_t] {
            XCTAssertEqual(
                AgentAncestryQuery.nearestAgentName(for: pid, in: current, lineage: registry, memo: &memo),
                AgentAncestryQuery.nearestAgentName(for: pid, in: current, lineage: registry),
                "pid \(pid)"
            )
        }
        // 已退出的 cargo 被别人的链路过,但单独查它仍是 nil。
        XCTAssertNil(AgentAncestryQuery.nearestAgentName(for: 12, in: current, lineage: registry, memo: &memo))
    }

    // MARK: 安全终止

    /// 父链成环(异常快照):按已访问 pid 终止,不标。
    func testCyclicParentChainTerminatesWithoutLabelling() {
        let current = snapshot([
            RawProcess(pid: 60, parentPID: 61, executablePath: "/usr/local/bin/node"),
            RawProcess(pid: 61, parentPID: 60, executablePath: "/usr/local/bin/node"),
        ])
        XCTAssertNil(agent(for: 60, snapshot: current))
    }

    /// 查询的 pid 不在快照(下钻期间进程退出):nil。
    func testProcessMissingFromSnapshotYieldsNil() {
        XCTAssertNil(agent(for: 100, snapshot: snapshot([launchd(), zcode()])))
    }
}
