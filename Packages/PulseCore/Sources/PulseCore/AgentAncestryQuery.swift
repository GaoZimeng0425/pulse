import Foundation

/// 「由哪个 AI 助手拉起」(agent-lineage-badge/01,纯函数):从进程自身沿父链向上,
/// 第一个名字命中识别表(`AgentNameTable`)的即所属助手——取**最近的**那个
/// (助手套助手时,内层助手拉起的进程算内层的)。
///
/// 上行口径与父链面包屑(`ParentChainQuery`)一致:
/// 1. 活链优先——沿快照里的存活 ppid 向上走;
/// 2. 链断(中间父已死)或被重挂 launchd(现父 = 1 但出生记录另有亲父)时,
///    从断点进程自己的出生记录继续上溯——出生记录是父链的出生快照;
/// 3. 终点——命中助手;或 launchd / 无记录可查。**不因 bundle 祖先止步**(与面包屑
///    的一处有意不同):Xcode 工具链的 xcodebuild / clang 可执行本身就在 Xcode.app 里,
///    拉起它的助手在更上一层——照面包屑的规则在宿主处停,这些行永远标不出来。
///
/// 这是「谁拉起的」的判别,**不改归属**:助手拉起的进程仍记到项目头上
/// (project-visibility/02,2026-10-25 用户拍板)。
/// 环(异常父链)按已访问 pid 终止;查询的 pid 不在快照(下钻期间退出)返回 nil。
public enum AgentAncestryQuery {
    /// pid 的最近助手名;不是助手拉起的为 nil。
    public static func nearestAgentName(
        for pid: pid_t,
        in snapshot: ProcessSnapshot,
        lineage: LineageRegistry
    ) -> String? {
        var memo: [pid_t: String?] = [:]
        return nearestAgentName(for: pid, in: snapshot, lineage: lineage, memo: &memo)
    }

    /// 带记忆化的版本:同一条链上的 pid 结论相同,调用方逐 pid 查(一个组里的进程多共享
    /// 祖先)时不重复上行。`memo` 只记沿途**还在快照里**的 pid——只有它们自己来查才会
    /// 走到这条链;已退出、仅存于出生登记的祖先单独来查是 nil,不替它记结论。
    public static func nearestAgentName(
        for pid: pid_t,
        in snapshot: ProcessSnapshot,
        lineage: LineageRegistry,
        memo: inout [pid_t: String?]
    ) -> String? {
        if let cached = memo[pid] {
            return cached
        }
        let processesByPID = snapshot.processesByPID
        guard processesByPID[pid] != nil else { return nil }
        var visitedPath: [pid_t] = []
        let result = walk(from: pid, processesByPID: processesByPID, lineage: lineage, visitedPath: &visitedPath)
        for visitedPID in visitedPath where processesByPID[visitedPID] != nil {
            memo[visitedPID] = result
        }
        return result
    }

    private static func walk(
        from pid: pid_t,
        processesByPID: [pid_t: RawProcess],
        lineage: LineageRegistry,
        visitedPath: inout [pid_t]
    ) -> String? {
        guard var current = processesByPID[pid] else { return nil }
        var visited = Set<pid_t>([pid])
        var liveChainBroken = false

        // MARK: 活链:沿存活 ppid 向上,直到命中 / 链断 / 遇 launchd。

        while !liveChainBroken {
            visitedPath.append(current.pid)
            if let agent = agentName(current.identity, pid: current.pid) {
                return agent
            }
            switch current.parentPID {
            case 0:
                liveChainBroken = true
            case 1:
                // 现父是 launchd:出生即在 launchd 之下则无从上溯;出生记录另有亲父
                // (中间父死后的重挂)则由登记链接管。
                if let record = lineage.entries[current.pid], record.parentPID != 1, record.parentPID != 0 {
                    liveChainBroken = true
                } else {
                    return nil
                }
            default:
                guard let parent = processesByPID[current.parentPID], visited.insert(parent.pid).inserted else {
                    liveChainBroken = true // 中间父已死 / 父链成环
                    break
                }
                current = parent
            }
        }

        // MARK: 出生链:从断点进程自己的出生记录继续上溯(GLOSSARY 出生登记)。

        var chainPID = current.pid
        while let record = lineage.entries[chainPID] {
            let parentPID = record.parentPID
            guard parentPID != 0, parentPID != 1 else { return nil } // 出生即在 launchd 之下
            guard visited.insert(parentPID).inserted else { return nil } // 登记链成环
            // 父的出生记录优先;没登记过但还活着(在快照里)也能认。
            guard let parent = lineage.entries[parentPID]?.identity ?? processesByPID[parentPID]?.identity else {
                return nil // 父从未被登记也不在快照:不臆造
            }
            visitedPath.append(parentPID)
            if let agent = agentName(parent, pid: parentPID) {
                return agent
            }
            chainPID = parentPID
        }
        return nil
    }

    /// 进程名与进程行 / 父链面包屑同口径(`PulseFormat.processName`)。
    private static func agentName(_ identity: ProcessIdentity, pid: pid_t) -> String? {
        AgentNameTable.agent(
            for: PulseFormat.processName(executablePath: identity.executablePath, argv: identity.argv, pid: pid)
        )
    }
}
