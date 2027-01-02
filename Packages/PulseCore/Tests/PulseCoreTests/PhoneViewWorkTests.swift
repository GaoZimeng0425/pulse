@testable import PulseCore
import XCTest

final class PhoneViewWorkTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)

    private func process(_ pid: pid_t) -> RawProcess {
        RawProcess(pid: pid, parentPID: 1)
    }

    private func project(
        _ root: String,
        worktree: String?,
        cpu: Double,
        memory: UInt64,
        pids: [pid_t] = []
    ) -> ProcessGroup {
        ProcessGroup(
            id: .project(root: root, worktreeName: worktree),
            name: (root as NSString).lastPathComponent + (worktree.map { " @ \($0)" } ?? ""),
            processes: pids.map(process), cpuPercent: cpu, memoryBytes: memory
        )
    }

    func testProjectsFoldWorktreesAndMergeTodayTokens() {
        let rows = PhoneViewWork.projects(
            groups: [
                project("/w/pulse", worktree: nil, cpu: 10, memory: 100),
                project("/w/pulse", worktree: "phone", cpu: 5, memory: 50),
            ],
            tokens: ["pulse": 7, "vela": 9]
        )

        // 按今日 token 从多到少。
        XCTAssertEqual(rows.map(\.name), ["vela", "pulse"])
        XCTAssertEqual(rows.map(\.tokens), [9, 7])
        XCTAssertEqual(rows.map(\.cpuPercent), [0, 15])
        XCTAssertEqual(rows.last?.memoryBytes, 150)
    }

    func testTodayProjectTokensSumSourcesAndSkipOtherDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current

        let totals = PhoneViewWork.todayTokens(
            rows: [("1970-01-01", "pulse", 2), ("1970-01-01", "pulse", 3), ("1969-12-31", "pulse", 100)],
            calendar: calendar, now: now
        )

        XCTAssertEqual(totals, ["pulse": 5])
    }

    func testDevServerIsNamedAfterItsProject() {
        let server = DevServerStatus(
            pid: 42, kind: .vite, displayName: "vite", memoryBytes: 10, idleSeconds: 700, listeningPorts: [5173]
        )

        let rows = PhoneViewWork.services(
            [server], groups: [project("/w/pulse", worktree: nil, cpu: 0, memory: 0, pids: [42])]
        )

        XCTAssertEqual(rows, [.init(name: "vite", project: "pulse", ports: [5173], memoryBytes: 10, idleSeconds: 700)])
    }

    func testQuotaDropsAWindowThatAlreadyReset() {
        let quota = PhoneViewWork.quota(
            ClaudeUsageSnapshot(
                fiveHour: .init(usedPercentage: 80, resetsAt: now.addingTimeInterval(-1)),
                sevenDay: .init(usedPercentage: 30, resetsAt: now.addingTimeInterval(60))
            ),
            now: now
        )

        XCTAssertNil(quota.fiveHour)
        XCTAssertEqual(quota.sevenDay, .init(usedPercentage: 30, resetsAt: 1_060_000))
    }
}
