@testable import PulseCore
import XCTest

/// 接缝:孤儿滞留计时器(alert-spike-route/01)。滞留口径(GLOSSARY「孤儿滞留」):
/// 从 Pulse 观察到该进程成为孤儿的那一轮起算,到当前轮经过的秒数。全合成时刻,
/// 零真实等待。覆盖:首轮起算 / 连续在场随时刻增长 / 离场再回按重新观察到起算 /
/// pid 复用(身份三元组变)从头计 / 不在场移出。
final class OrphanLingerTrackerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// 孤儿成员快捷构造(node:可执行名;identity 三元组可逐用例定制)。
    private func member(
        _ pid: pid_t,
        identity: ProcessIdentity = ProcessIdentity(
            executablePath: "/usr/local/bin/node", cwd: nil, argv: ["node"]
        )
    ) -> AlertOrphanObservation {
        AlertOrphanObservation(pid: pid, name: "node", identity: identity)
    }

    /// 首轮见到:从该轮起算,滞留 = 0(不臆断成进程启动时刻——更早的不可知)。
    func testFirstObservationReportsZeroLinger() {
        var tracker = OrphanLingerTracker()
        let snapshots = tracker.record([member(42)], at: t0)
        XCTAssertEqual(snapshots, [AlertOrphanSnapshot(pid: 42, name: "node", lingerSeconds: 0)])
    }

    /// 连续在场:滞留随时刻增长。
    func testContinuousPresenceGrowsWithTime() {
        var tracker = OrphanLingerTracker()
        _ = tracker.record([member(42)], at: t0)
        let next = tracker.record([member(42)], at: t0.addingTimeInterval(60))
        XCTAssertEqual(next.first?.lingerSeconds ?? -1, 60, accuracy: 0.001)
    }

    /// 离场移出;同身份再回来 = 重新观察到,从回归那轮起算。
    func testReturnAfterAbsenceRestartsFromReentryRound() {
        var tracker = OrphanLingerTracker()
        _ = tracker.record([member(42)], at: t0)
        _ = tracker.record([], at: t0.addingTimeInterval(60)) // 进程重新归属,离场
        let returned = tracker.record([member(42)], at: t0.addingTimeInterval(120))
        XCTAssertEqual(returned.map(\.lingerSeconds), [0], "再回归按重新观察到起算")
    }

    /// pid 复用(同 pid 身份三元组变了)= 新主体:读数从复用那轮起算。
    func testPIDReuseRestartsCounting() {
        var tracker = OrphanLingerTracker()
        _ = tracker.record([member(42)], at: t0)
        _ = tracker.record([member(42)], at: t0.addingTimeInterval(600))
        let reused = tracker.record(
            [member(42, identity: ProcessIdentity(
                executablePath: "/usr/local/bin/node", cwd: nil, argv: ["node", "server.js"]
            ))],
            at: t0.addingTimeInterval(1200)
        )
        XCTAssertEqual(reused.map(\.lingerSeconds), [0], "身份三元组变了 = 新主体,从头计")
    }

    /// 多个孤儿进程各自独立计时(逐进程判定)。
    func testMultipleOrphansTrackIndependently() {
        var tracker = OrphanLingerTracker()
        _ = tracker.record([member(42), member(43)], at: t0)
        let next = tracker.record([member(42), member(43)], at: t0.addingTimeInterval(300))
        XCTAssertEqual(next.map(\.pid), [42, 43])
        for snapshot in next {
            XCTAssertEqual(snapshot.lingerSeconds, 300, accuracy: 0.001)
        }
    }
}
