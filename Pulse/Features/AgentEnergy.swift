import Foundation
import PulseCore

// MARK: - AI 助手能耗聚合(p3-root-mcp/04):纯值聚合

/// 同名聚合后的进程能耗 → 助手聚合行。识别表在核心包 `AgentNameTable`(agent-lineage-badge/01
/// 上移:下钻进程行的助手芯片与这张卡共用同一张表,「谁算助手」只钉一次)。
/// 表外进程不进卡:卡只答「哪个 AI 助手在耗电」,全进程视角归既有排行与历史页。
enum AgentEnergyTable {
    /// 同名聚合后的(name, impact)表 → 助手聚合行(impact 降序)。
    /// processCount = 命中该助手的**不同进程名**个数(同名多 pid 已先行聚合)。
    static func group(_ nameImpacts: [(name: String, impact: Double)]) -> [AgentEnergyEntry] {
        var impact: [String: Double] = [:]
        var count: [String: Int] = [:]
        for (name, value) in nameImpacts {
            guard let agent = AgentNameTable.agent(for: name) else { continue }
            impact[agent, default: 0] += value
            count[agent, default: 0] += 1
        }
        return impact
            .map { AgentEnergyEntry(agent: $0.key, impact: $0.value, processCount: count[$0.key] ?? 0) }
            .sorted { $0.impact > $1.impact }
    }

    /// 助手聚合行 → 模块排行卡行(共用卡渲染;meter 按榜首归一,既有口径)。
    /// 能耗量纲 = powermetrics Energy Impact(千级,票 03 记档),非活动监视器 0-100 口径。
    static func rankingRows(_ agents: [AgentEnergyEntry]) -> [ModuleRankingRow] {
        let leader = agents.map(\.impact).max() ?? 0
        return agents.map { entry in
            ModuleRankingRow(
                id: "agent:\(entry.agent)",
                name: entry.agent,
                primary: entry.impact,
                primaryText: format(entry.impact),
                subtitle: "\(entry.processCount) 个进程",
                meterFraction: MeterNormalization.fraction(entry.impact, leader: leader)
            )
        }
    }

    /// 主值文案:<100 一位小数,≥100 取整(千级量纲下小数无意义)。
    static func format(_ value: Double) -> String {
        value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }
}

/// 助手聚合行(纯值):助手名 + 能耗合计 + 命中的进程名数。
struct AgentEnergyEntry: Sendable, Equatable, Identifiable {
    let agent: String
    let impact: Double
    let processCount: Int

    var id: String {
        agent
    }
}
