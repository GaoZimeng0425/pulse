import Foundation

// 副屏(phone-view/01,ADR-0014):给安卓设备的只读快照与它的极简 HTTP。

/// 副屏一次取到的全部读数。只增字段不升版本;改字段含义或删字段才升。
public struct PhoneViewSnapshot: Codable, Equatable, Sendable {
    public static let currentProtocol = 1
    /// 每张榜最多带几行:够平板横屏放满。
    public static let rowLimit = 20

    public struct Group: Codable, Equatable, Sendable {
        public let name: String
        public let cpuPercent: Double
        public let memoryBytes: UInt64
        public let processCount: Int
        public let isOrphan: Bool
        /// GroupCategory 原值;非 App 组靠它上色。
        public let category: String
    }

    public struct Agent: Codable, Equatable, Sendable {
        public let tool: String
        public let project: String
        public let name: String?
        /// "waiting" / "busy" / "idle",未知值原样透传。不含任何指令内容(ADR-0014)。
        public let state: String
        public let ageSeconds: Double?
        public let contextFraction: Double?
        /// ClaudeActivity 的状态词;没开钩子或没有事件时缺省。
        public let activity: String?
    }

    public let protocolVersion: Int
    /// 这台 Mac 的固定标识:令牌换过后重扫,副屏靠它认出是同一台。
    public let instanceID: String
    /// 采样时刻,Unix 毫秒。
    public let takenAt: Int64
    public let cpuLoad: Double
    /// 内存读失败时两项都缺省,不拿 0 顶替。
    public let memoryUsedBytes: UInt64?
    public let memoryTotalBytes: UInt64?
    public let cpuGroups: [Group]
    public let memoryGroups: [Group]
    public let agents: [Agent]
    /// 今天的 token 用量(账本口径,实际值);账本还没数据时缺省。
    public let todayTokens: Int?
    public let vitals: PhoneViewVitals
    public let series: PhoneViewSeries.Columns
    /// 最近 14 天每日 token,从早到晚;账本还没数据时为空。
    public let dailyTokens: [Int]
    public let quota: PhoneViewWork.Quota
    public let services: [PhoneViewWork.Service]
    public let projects: [PhoneViewWork.Project]
    /// 特权助手没装或还没读到时缺省。
    public let energy: PhoneViewEnergy?
    public let cards: [PhoneViewCard]
    public let usage: PhoneViewUsage?

    public static func make(
        takenAt: Date,
        cpuLoad: Double,
        memory: MemoryBreakdown?,
        groups: [ProcessGroup],
        agents: AgentSnapshot,
        todayTokens: Int?,
        instanceID: String,
        vitals: PhoneViewVitals = PhoneViewVitals(),
        series: PhoneViewSeries = PhoneViewSeries(),
        dailyTokens: [Int] = [],
        devServers: [DevServerStatus] = [],
        projectTokens: [String: Int] = [:],
        energy: PhoneViewEnergy? = nil,
        cards: [PhoneViewCard] = [],
        usage: PhoneViewUsage? = nil,
        activities: [String: ClaudeActivity] = [:]
    ) -> PhoneViewSnapshot {
        func rows(_ ranked: [ProcessGroup]) -> [Group] {
            ranked.prefix(rowLimit).map {
                Group(
                    name: $0.name,
                    cpuPercent: $0.cpuPercent,
                    memoryBytes: $0.memoryBytes,
                    processCount: $0.processes.count,
                    isOrphan: $0.category == .orphan,
                    category: $0.category.rawValue
                )
            }
        }
        return PhoneViewSnapshot(
            protocolVersion: currentProtocol,
            instanceID: instanceID,
            takenAt: Int64((takenAt.timeIntervalSince1970 * 1000).rounded()),
            cpuLoad: cpuLoad,
            memoryUsedBytes: memory?.usedBytes,
            memoryTotalBytes: memory?.totalBytes,
            cpuGroups: rows(Leaderboard.ranked(groups, by: \.cpuPercent, id: \.id)),
            memoryGroups: rows(Leaderboard.ranked(groups, by: \.memoryBytes, id: \.id)),
            agents: agentRows(agents, activities: activities, now: takenAt),
            todayTokens: todayTokens,
            vitals: vitals,
            series: series.columns,
            dailyTokens: dailyTokens,
            quota: PhoneViewWork.quota(agents.usage, now: takenAt),
            services: PhoneViewWork.services(devServers, groups: groups),
            projects: PhoneViewWork.projects(groups: groups, tokens: projectTokens),
            energy: energy,
            cards: cards,
            usage: usage
        )
    }

    /// 等你处理的排最前,其次在忙;同档保持来源里的顺序。
    private static func agentRows(
        _ snapshot: AgentSnapshot, activities: [String: ClaudeActivity], now: Date
    ) -> [Agent] {
        let claude = snapshot.claudeSessions.map { session in
            let shown = ClaudeActivity.resolve(
                status: session.status?.lowercased() ?? "idle",
                activity: activities[session.sessionId], now: now
            )
            return Agent(
                tool: "Claude", project: session.projectName, name: session.name,
                state: shown.state,
                ageSeconds: session.ageSeconds, contextFraction: session.contextFraction,
                activity: shown.activity
            )
        }
        // ZCode 只有"还有没有活跃 agent",结束的会话不上屏。
        let zcode = snapshot.zcodeSessions.filter { $0.activeAgents > 0 }.map {
            Agent(
                tool: "ZCode", project: $0.workspaceName ?? "ZCode", name: nil,
                state: "busy", ageSeconds: nil, contextFraction: nil, activity: nil
            )
        }
        let openCode = snapshot.opencodeSessions.map {
            Agent(
                tool: "OpenCode", project: $0.projectName, name: nil,
                state: "running", ageSeconds: $0.ageSeconds, contextFraction: nil, activity: nil
            )
        }
        let order = ["waiting": 0, "busy": 1]
        let all = claude + zcode + openCode
        return all.indices
            .sorted { (order[all[$0].state] ?? 2, $0) < (order[all[$1].state] ?? 2, $1) }
            .prefix(rowLimit)
            .map { all[$0] }
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }
}

/// 只认一个读请求;不支持 keep-alive,响应即关连接。
public enum PhoneViewHTTP {
    public static let maxHeadBytes = 8192

    public struct Request: Equatable, Sendable {
        public let method: String
        public let path: String
        public let token: String?

        public init(method: String, path: String, token: String?) {
            self.method = method
            self.path = path
            self.token = token
        }
    }

    public enum Parsed: Equatable, Sendable {
        case incomplete
        case invalid
        case request(Request)
    }

    public struct Response: Equatable, Sendable {
        public let status: Int
        public let body: Data

        public var serialized: Data {
            let reason = switch status {
            case 200: "OK"
            case 401: "Unauthorized"
            case 403: "Forbidden"
            case 404: "Not Found"
            case 503: "Service Unavailable"
            default: "Bad Request"
            }
            let head = "HTTP/1.1 \(status) \(reason)\r\n"
                + "Content-Type: application/json; charset=utf-8\r\n"
                + "Content-Length: \(body.count)\r\n"
                + "Cache-Control: no-store\r\n"
                + "Connection: close\r\n\r\n"
            return Data(head.utf8) + body
        }

        public static func error(_ status: Int, _ code: String) -> Response {
            Response(status: status, body: Data(#"{"error":"\#(code)"}"#.utf8))
        }
    }

    public static func parse(_ data: Data) -> Parsed {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maxHeadBytes ? .invalid : .incomplete
        }
        let head = data[data.startIndex ..< end.lowerBound]
        guard head.count <= maxHeadBytes, let text = String(data: head, encoding: .utf8) else { return .invalid }
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count == 3, parts[2].hasPrefix("HTTP/") else { return .invalid }
        var token: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == "authorization" else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("Bearer ") {
                token = String(value.dropFirst("Bearer ".count))
            }
        }
        return .request(Request(method: String(parts[0]), path: String(parts[1]), token: token))
    }

    /// 路由。令牌与来源由监听侧先过 remote-link 的 Gate。
    public static func respond(
        to request: Request, snapshot: Data?, icons: Data? = nil, details: Data? = nil
    ) -> Response {
        let routes = ["/v1/snapshot": snapshot, "/v1/icons": icons, "/v1/details": details]
        guard request.method == "GET", let route = routes[request.path] else { return .error(404, "not_found") }
        guard let body = route else { return .error(503, "not_ready") }
        return Response(status: 200, body: body)
    }
}
