@testable import PulseCore
import XCTest

final class PhoneViewTests: XCTestCase {
    private func group(_ name: String, cpu: Double, memory: UInt64, orphan: Bool = false) -> ProcessGroup {
        ProcessGroup(
            id: orphan ? .orphan : .app(bundlePath: "/Applications/\(name).app"),
            name: name,
            processes: [],
            cpuPercent: cpu,
            memoryBytes: memory
        )
    }

    func testSnapshotRanksCpuAndMemoryIndependently() {
        let snapshot = PhoneViewSnapshot.make(
            takenAt: Date(timeIntervalSince1970: 1.5),
            cpuLoad: 42,
            memory: nil,
            groups: [group("a", cpu: 1, memory: 300), group("b", cpu: 9, memory: 100)],
            agents: .empty, todayTokens: nil, instanceID: "mac-1"
        )

        XCTAssertEqual(snapshot.protocolVersion, 1)
        XCTAssertEqual(snapshot.takenAt, 1500)
        XCTAssertEqual(snapshot.cpuGroups.map(\.name), ["b", "a"])
        XCTAssertEqual(snapshot.memoryGroups.map(\.name), ["a", "b"])
    }

    func testSnapshotMarksOrphansAndCapsRows() {
        let many = (0 ..< 20).map { group("g\($0)", cpu: Double($0), memory: 1) }
        let snapshot = PhoneViewSnapshot.make(
            takenAt: Date(), cpuLoad: 0, memory: nil,
            groups: many + [group("lost", cpu: 99, memory: 1, orphan: true)],
            agents: .empty, todayTokens: nil, instanceID: "mac-1"
        )

        XCTAssertEqual(snapshot.cpuGroups.count, PhoneViewSnapshot.rowLimit)
        XCTAssertEqual(snapshot.cpuGroups.first?.isOrphan, true)
        XCTAssertEqual(snapshot.cpuGroups.last?.isOrphan, false)
    }

    func testMemoryReadFailureIsAbsentNotZero() throws {
        let result = snapshot(agents: .empty)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: result.encoded()) as? [String: Any])

        XCTAssertNil(object["memoryUsedBytes"])
        XCTAssertNil(object["memoryTotalBytes"])
    }

    private func claude(_ pid: pid_t, _ status: String?, summary: String? = nil) -> ClaudeAgentSessionStatus {
        ClaudeAgentSessionStatus(
            pid: pid, sessionId: "s\(pid)", projectName: "p\(pid)", cwd: "/x", status: status,
            ageSeconds: 60, model: nil, contextTokens: 50, contextLimit: 200, subagentCount: 0,
            name: nil, taskSummary: summary
        )
    }

    private func zcode(_ id: String, active: Int) -> ZCodeSessionStatus {
        ZCodeSessionStatus(
            sessionId: id, workspaceName: id, activeAgents: active, totalAgents: 2,
            totalTokens: nil, updatedAgoSeconds: 1
        )
    }

    private func snapshot(agents: AgentSnapshot, todayTokens: Int? = nil) -> PhoneViewSnapshot {
        PhoneViewSnapshot.make(
            takenAt: Date(), cpuLoad: 0, memory: nil, groups: [],
            agents: agents, todayTokens: todayTokens, instanceID: "mac-1"
        )
    }

    func testAgentsPutWaitingFirstThenBusyThenIdle() {
        let result = snapshot(agents: AgentSnapshot(
            claudeSessions: [claude(1, "idle"), claude(2, "busy"), claude(3, "waiting")],
            usage: nil,
            zcodeSessions: []
        ))

        XCTAssertEqual(result.agents.map(\.state), ["waiting", "busy", "idle"])
        XCTAssertEqual(result.agents.first?.contextFraction, 0.25)
    }

    func testFinishedZCodeSessionsAreLeftOut() {
        let result = snapshot(agents: AgentSnapshot(
            claudeSessions: [], usage: nil,
            zcodeSessions: [zcode("done", active: 0), zcode("live", active: 1)]
        ))

        XCTAssertEqual(result.agents.map(\.project), ["live"])
        XCTAssertEqual(result.agents.first?.tool, "ZCode")
    }

    /// ADR-0014:指令内容不出本机。
    func testPromptTextNeverLeavesTheMac() throws {
        let result = snapshot(agents: AgentSnapshot(
            claudeSessions: [claude(1, "busy", summary: "secret-prompt")], usage: nil, zcodeSessions: []
        ))

        let json = try XCTUnwrap(String(bytes: result.encoded(), encoding: .utf8))

        XCTAssertFalse(json.contains("secret-prompt"))
    }

    func testParsesBearerToken() {
        let head = Data("GET /v1/snapshot HTTP/1.1\r\nauthorization: Bearer abc\r\n\r\n".utf8)

        XCTAssertEqual(
            PhoneViewHTTP.parse(head),
            .request(PhoneViewHTTP.Request(method: "GET", path: "/v1/snapshot", token: "abc"))
        )
    }

    func testParseWaitsForFullHeadAndRejectsOversized() {
        XCTAssertEqual(PhoneViewHTTP.parse(Data("GET / HTTP/1.1\r\n".utf8)), .incomplete)
        XCTAssertEqual(PhoneViewHTTP.parse(Data(repeating: 0x61, count: 9000)), .invalid)
        XCTAssertEqual(PhoneViewHTTP.parse(Data("nonsense\r\n\r\n".utf8)), .invalid)
    }

    func testOnlyGetSnapshotIsServed() {
        let body = Data("{}".utf8)
        func status(_ method: String, _ path: String, snapshot: Data?) -> Int {
            PhoneViewHTTP.respond(to: .init(method: method, path: path, token: nil), snapshot: snapshot).status
        }

        XCTAssertEqual(status("GET", "/v1/snapshot", snapshot: body), 200)
        XCTAssertEqual(status("GET", "/v1/snapshot", snapshot: nil), 503)
        XCTAssertEqual(status("POST", "/v1/snapshot", snapshot: body), 404)
        XCTAssertEqual(status("GET", "/", snapshot: body), 404)
    }
}
