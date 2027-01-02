import Foundation

// 副屏的"项目与服务"页(phone-view/08):Claude 额度、dev server、项目归因。

public enum PhoneViewWork {
    public struct Window: Codable, Equatable, Sendable {
        public let usedPercentage: Int
        /// Unix 毫秒;快照没给时缺省。
        public let resetsAt: Int64?

        public init(usedPercentage: Int, resetsAt: Int64?) {
            self.usedPercentage = usedPercentage
            self.resetsAt = resetsAt
        }
    }

    public struct Quota: Codable, Equatable, Sendable {
        public let fiveHour: Window?
        public let sevenDay: Window?
    }

    public struct Service: Codable, Equatable, Sendable {
        public let name: String
        public let project: String?
        public let ports: [UInt16]
        public let memoryBytes: UInt64
        /// nil = 最近 10 分钟有活动。
        public let idleSeconds: Double?

        public init(name: String, project: String?, ports: [UInt16], memoryBytes: UInt64, idleSeconds: Double?) {
            self.name = name
            self.project = project
            self.ports = ports
            self.memoryBytes = memoryBytes
            self.idleSeconds = idleSeconds
        }
    }

    public struct Project: Codable, Equatable, Sendable {
        public let name: String
        public let cpuPercent: Double
        public let memoryBytes: UInt64
        public let tokens: Int
    }

    /// 已经过了重置时刻的窗口不上屏:缓存里的百分比是上一个周期的。
    public static func quota(_ usage: ClaudeUsageSnapshot?, now: Date) -> Quota {
        func window(_ value: ClaudeUsageSnapshot.Window?) -> Window? {
            guard let value, value.resetsAt.map({ $0 > now }) ?? true else { return nil }
            return Window(
                usedPercentage: value.usedPercentage,
                resetsAt: value.resetsAt.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }
            )
        }
        return Quota(fiveHour: window(usage?.fiveHour), sevenDay: window(usage?.sevenDay))
    }

    public static func services(_ servers: [DevServerStatus], groups: [ProcessGroup]) -> [Service] {
        let projectByPID = groups.filter { $0.category == .project }.reduce(into: [pid_t: String]()) { result, group in
            for process in group.processes {
                result[process.pid] = projectName(group)
            }
        }
        return servers.prefix(PhoneViewSnapshot.rowLimit).map {
            Service(
                name: $0.displayName, project: projectByPID[$0.pid], ports: $0.listeningPorts,
                memoryBytes: $0.memoryBytes, idleSeconds: $0.idleSeconds
            )
        }
    }

    /// 正在跑的项目组与今天用过 token 的项目,按名字并到一起;worktree 折回主仓。
    public static func projects(groups: [ProcessGroup], tokens: [String: Int]) -> [Project] {
        let running = Dictionary(grouping: groups.filter { $0.category == .project }, by: projectName)
        return Set(running.keys).union(tokens.keys)
            .map { name in
                let own = running[name] ?? []
                return Project(
                    name: name,
                    cpuPercent: own.reduce(0) { $0 + $1.cpuPercent },
                    memoryBytes: own.reduce(0) { $0 + $1.memoryBytes },
                    tokens: tokens[name] ?? 0
                )
            }
            .sorted { ($0.tokens, $0.cpuPercent, $1.name) > ($1.tokens, $1.cpuPercent, $0.name) }
            .prefix(PhoneViewSnapshot.rowLimit)
            .map(\.self)
    }

    public static func todayTokens(
        rows: [(day: String, project: String, tokens: Int)],
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [String: Int] {
        let today = AgentUsageWindow.dayKey(now, calendar: calendar)
        return rows.reduce(into: [String: Int]()) { result, row in
            if row.day == today {
                result[row.project, default: 0] += row.tokens
            }
        }
    }

    private static func projectName(_ group: ProcessGroup) -> String {
        group.name.components(separatedBy: " @ ").first ?? group.name
    }
}
