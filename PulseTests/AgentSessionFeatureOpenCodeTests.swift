@testable import Pulse
import PulseCore
import XCTest

// agent-opencode/01:AgentSessionFeature 壳层对 OpenCode 的三条行为钉子——实例上屏并
// 进 git 采样目录集 / 后台服务不算实例 / 智能体页不可见不读盘。夹具全合成(假读源 +
// 合成进程表),时钟用注入的 takenAt,零真库。

/// 假 OpenCode 读源:按脚本回会话行,记下每次查库传的目录。@unchecked 前提:脚本与
/// 查询记录只在 NSLock 下读写(测试主线程改脚本,盘点的 utility 任务读——跨线程,锁即串行化)。
private final class StubOpenCodeReader: OpenCodeSessionReading, @unchecked Sendable {
    private let lock = NSLock()
    private var scripted: [String: [OpenCodeSessionRecord]] = [:]
    private var queries: [[String]] = []

    func script(_ records: [OpenCodeSessionRecord], in directory: String) {
        lock.lock()
        defer { lock.unlock() }
        scripted[directory] = records
    }

    var sessionQueries: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return queries
    }

    func opencodeSessions(in directories: [String]) -> [OpenCodeSessionRecord] {
        lock.lock()
        defer { lock.unlock() }
        queries.append(directories)
        return directories.flatMap { scripted[$0] ?? [] }
    }

    func opencodeConfigCandidates(cwd: String) -> [OpenCodeConfigFileRef] {
        []
    }

    func opencodeConfigFile(atPath path: String) -> Data? {
        nil
    }
}

/// 另两家的空读源:本文件只关心 OpenCode。
private struct EmptySessionReader: AgentSessionReading {
    func claudeRegistryFiles() -> [Data] { [] }
    func claudeUsageSnapshotFile() -> Data? { nil }
    func claudeTranscriptTail(cwd: String, sessionId: String) -> Data? { nil }
    func claudeSubagentCount(cwd: String, sessionId: String) -> Int { 0 }
    func zcodeAgentMetadataCandidates(lookback: TimeInterval, now: Date) -> [ZCodeMetadataCandidate] { [] }
    func zcodeAgentMetadata(atPath path: String) -> Data? { nil }
}

/// 假 git reader:只记被问到分支的目录。@unchecked 前提:调用记录只在 NSLock 下读写。
private final class StubGitReader: SessionGitStatusReading, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []

    var callLog: [String] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func gitHeadFile(cwd: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        calls.append(cwd)
        return Data("ref: refs/heads/main\n".utf8)
    }

    func gitStatusOutput(cwd: String) -> Data? {
        Data("".utf8)
    }
}

@MainActor
final class AgentSessionFeatureOpenCodeTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let agentsVisible = MonitorVisibility(mainWindowTab: .agents)
    private let otherTabVisible = MonitorVisibility(mainWindowTab: .cpu)
    private static let executable = "/Users/x/.bun/install/global/node_modules/@opencode/cli/bin/opencode.exe"

    private func opencodeProcess(pid: pid_t, cwd: String, args: [String]) -> RawProcess {
        RawProcess(
            pid: pid,
            parentPID: 1,
            executablePath: Self.executable,
            argv: ["opencode"] + args,
            cwd: cwd,
            startTime: t0.addingTimeInterval(-30)
        )
    }

    private func session(_ id: String, directory: String) -> OpenCodeSessionRecord {
        let columns = OpenCodeSessionColumns(
            id: id, directory: directory, title: "Fix login", agent: "build",
            model: #"{"id":"glm-5.3","providerID":"p"}"#,
            inputTokens: 1_500_000, outputTokens: 2000
        )
        guard let record = OpenCodeSessionRecord(columns: columns) else {
            preconditionFailure("夹具列齐全,构造不应失败")
        }
        return record
    }

    /// 一轮主干上下文(AlertCenterToastTests.round 同款);takenAt 注入。
    private func round(at takenAt: Date, processes: [RawProcess]) -> RoundContext {
        let snapshot = ProcessSnapshot(takenAt: takenAt, processes: processes)
        var spine = RoundSpine(configuration: GroupingConfiguration(projectRoots: []))
        return spine.advance(SamplingUpdate(
            snapshot: snapshot,
            diff: CPUDiffer.diff(previous: nil, current: snapshot),
            cpu: CPULoadBreakdown(total: 10, user: 10, system: 0),
            rankings: .empty
        ))
    }

    /// 等后台盘点批落地(detached → MainActor 回跳);到上限即停,交由断言报失败。
    private func settle(timeout: TimeInterval = 2, until condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testLiveInstanceSurfacesAsSessionAndJoinsGitSampling() async {
        let opencode = StubOpenCodeReader()
        opencode.script([session("ses_1", directory: "/repo")], in: "/repo")
        let git = StubGitReader()
        let feature = AgentSessionFeature(reader: EmptySessionReader(), opencodeReader: opencode, gitReader: git)
        feature.visibilityChanged(agentsVisible)

        feature.onRound(round(at: t0, processes: [opencodeProcess(pid: 77, cwd: "/repo", args: ["run", "fix"])]))
        await settle { feature.snapshot.opencodeSessions.count == 1 }
        let row = feature.snapshot.opencodeSessions.first
        XCTAssertEqual(row?.pid, 77)
        XCTAssertEqual(row?.cwd, "/repo")
        XCTAssertEqual(row?.mode, .run)
        XCTAssertEqual(row?.title, "Fix login")
        XCTAssertEqual(row?.model?.displayName, "glm-5.3")
        XCTAssertEqual(row?.tokens?.total, 1_502_000)
        XCTAssertEqual(row?.ageSeconds, 30)

        // 实例的工作目录并入 git 采样目录集(与另两家同一条路)。
        await settle { git.callLog.contains("/repo") }
        XCTAssertEqual(git.callLog, ["/repo"])
    }

    func testBackgroundServiceIsNotAnInstanceAndNothingIsRead() async {
        let opencode = StubOpenCodeReader()
        let feature = AgentSessionFeature(reader: EmptySessionReader(), opencodeReader: opencode, gitReader: nil)
        feature.visibilityChanged(agentsVisible)

        feature.onRound(round(
            at: t0,
            processes: [opencodeProcess(pid: 1, cwd: "/Users/x", args: ["serve", "--service"])]
        ))
        await settle(timeout: 0.3) { false } // 等一小段,确认没有东西上屏
        XCTAssertTrue(feature.snapshot.opencodeSessions.isEmpty)
        XCTAssertTrue(opencode.sessionQueries.isEmpty)
    }

    func testInvisibleAgentsPageDoesNotReadUntilItBecomesVisible() async {
        let opencode = StubOpenCodeReader()
        let feature = AgentSessionFeature(reader: EmptySessionReader(), opencodeReader: opencode, gitReader: nil)
        feature.visibilityChanged(otherTabVisible)

        feature.onRound(round(at: t0, processes: [opencodeProcess(pid: 9, cwd: "/repo", args: [])]))
        await settle(timeout: 0.3) { false }
        XCTAssertTrue(opencode.sessionQueries.isEmpty, "智能体页不可见时不得读 OpenCode 会话库")

        // 页面打开即补一轮,不等下一拍。
        feature.visibilityChanged(agentsVisible)
        await settle { !opencode.sessionQueries.isEmpty }
        XCTAssertEqual(opencode.sessionQueries.first, ["/repo"])
        await settle { feature.snapshot.opencodeSessions.count == 1 }
        XCTAssertEqual(feature.snapshot.opencodeSessions.first?.mode, .tui)
    }
}
