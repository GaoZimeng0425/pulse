import Foundation

// 副屏的耗电排行(phone-view/09):与 Mac 弹窗同一口径——占全机能耗指数合计的比例,副带指数原值。

public struct PhoneViewEnergy: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let name: String
        public let share: Double
        public let index: Double
        /// 只有 AI 助手行带进程数。
        public let processes: Int?

        public init(name: String, share: Double, index: Double, processes: Int?) {
            self.name = name
            self.share = share
            self.index = index
            self.processes = processes
        }
    }

    public let apps: [Row]
    public let agents: [Row]

    /// 合计为 0 = 没有可信读数,整块缺省。
    public static func make(
        apps: [(name: String, impact: Double)],
        agents: [(name: String, impact: Double, processes: Int)],
        totalImpact: Double
    ) -> PhoneViewEnergy? {
        guard totalImpact > 0 else { return nil }
        return PhoneViewEnergy(
            apps: apps.map { Row(name: $0.name, share: $0.impact / totalImpact, index: $0.impact, processes: nil) },
            agents: agents.map {
                Row(name: $0.name, share: $0.impact / totalImpact, index: $0.impact, processes: $0.processes)
            }
        )
    }
}
