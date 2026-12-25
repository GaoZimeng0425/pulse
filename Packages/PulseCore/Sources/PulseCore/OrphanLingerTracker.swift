import Foundation

// MARK: - 孤儿滞留计时(alert-spike-route/01,纯值)

// 滞留口径(GLOSSARY「孤儿滞留」):从 Pulse **观察到该进程成为孤儿**的那一轮起算,
// 到当前轮经过的秒数。app 启动时已是孤儿的,从启动后首轮起算——更早的不可知,
// 不臆断成进程启动时刻;离场(退出或重新归属)移出,同 pid 身份三元组变了
// (pid 复用)= 新主体,从复用那轮起算。单测见 OrphanLingerTrackerTests。

/// 孤儿滞留的观察行(计时器输入):AlertCenter 每轮从孤儿组成员折出——进程名取
/// `PulseFormat.processName` 口径,身份三元组用于判别 pid 复用。
public struct AlertOrphanObservation: Sendable {
    public let pid: pid_t
    public let name: String
    public let identity: ProcessIdentity

    public init(pid: pid_t, name: String, identity: ProcessIdentity) {
        self.pid = pid
        self.name = name
        self.identity = identity
    }
}

/// 孤儿滞留计时器(纯值):每轮吃孤儿组成员 + 时刻,维护「首次观察到是孤儿的
/// 时刻」表,吐出本轮 AlertOrphanSnapshot。**规则关着也照常推进**(由调用方保证,
/// AlertCenter.onRound 无条件喂)——开关只拦评估不拦计时,否则开了规则要再等
/// 一个阈值才响。时刻全部由调用方注入(AlertEngine 同款合成时间轴纪律)。
public struct OrphanLingerTracker: Sendable {
    /// 单 pid 的在场观察:身份三元组 + 首次观察到是孤儿的时刻。
    private struct Observation: Sendable {
        let identity: ProcessIdentity
        let firstObservedAt: Date
    }

    private var observations: [pid_t: Observation] = [:]

    public init() {}

    /// 推进一轮:登记本轮在场的孤儿成员并折出喂食行(顺序 = 传入顺序)。
    /// 不在场的移出——进程退出或重新归属(回到项目 / App 等)都算离场,
    /// 再回来按重新观察到起算。
    public mutating func record(
        _ members: [AlertOrphanObservation], at now: Date
    ) -> [AlertOrphanSnapshot] {
        let presentPIDs = Set(members.map(\.pid))
        observations = observations.filter { presentPIDs.contains($0.key) }
        return members.map { member in
            // 同 pid 同身份 = 一直在场,沿用首次观察时刻;没有记录或身份变了
            // (pid 复用)= 本轮起算。同 pid 同身份复现视为同主体(不可辨伪,
            // 身份三元组就是归组引擎可得的全部身份)。
            let firstObservedAt = observations[member.pid].flatMap { observation in
                observation.identity == member.identity ? observation.firstObservedAt : nil
            } ?? now
            observations[member.pid] = Observation(
                identity: member.identity, firstObservedAt: firstObservedAt
            )
            // 时钟回拨的防御:滞留时长不会为负,钳 0(与 PulseFormat.duration 同向)。
            return AlertOrphanSnapshot(
                pid: member.pid,
                name: member.name,
                lingerSeconds: max(0, now.timeIntervalSince(firstObservedAt))
            )
        }
    }
}
