import Foundation

// 副屏(phone-view/01,ADR-0014):给安卓设备的只读快照与它的极简 HTTP。

/// 副屏一次取到的全部读数。只增字段不升版本;改字段含义或删字段才升。
public struct PhoneViewSnapshot: Codable, Equatable, Sendable {
    public static let currentProtocol = 1
    /// 每张榜最多带几行:平板横屏也放不下更多。
    public static let rowLimit = 12

    public struct Group: Codable, Equatable, Sendable {
        public let name: String
        public let cpuPercent: Double
        public let memoryBytes: UInt64
        public let processCount: Int
        public let isOrphan: Bool
    }

    public let protocolVersion: Int
    /// 采样时刻,Unix 毫秒。
    public let takenAt: Int64
    public let cpuLoad: Double
    /// 内存读失败时两项都缺省,不拿 0 顶替。
    public let memoryUsedBytes: UInt64?
    public let memoryTotalBytes: UInt64?
    public let cpuGroups: [Group]
    public let memoryGroups: [Group]

    public static func make(
        takenAt: Date,
        cpuLoad: Double,
        memory: MemoryBreakdown?,
        groups: [ProcessGroup]
    ) -> PhoneViewSnapshot {
        func rows(_ ranked: [ProcessGroup]) -> [Group] {
            ranked.prefix(rowLimit).map {
                Group(
                    name: $0.name,
                    cpuPercent: $0.cpuPercent,
                    memoryBytes: $0.memoryBytes,
                    processCount: $0.processes.count,
                    isOrphan: $0.category == .orphan
                )
            }
        }
        return PhoneViewSnapshot(
            protocolVersion: currentProtocol,
            takenAt: Int64((takenAt.timeIntervalSince1970 * 1000).rounded()),
            cpuLoad: cpuLoad,
            memoryUsedBytes: memory?.usedBytes,
            memoryTotalBytes: memory?.totalBytes,
            cpuGroups: rows(Leaderboard.ranked(groups, by: \.cpuPercent, id: \.id)),
            memoryGroups: rows(Leaderboard.ranked(groups, by: \.memoryBytes, id: \.id))
        )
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
    public static func respond(to request: Request, snapshot: Data?) -> Response {
        guard request.method == "GET", request.path == "/v1/snapshot" else { return .error(404, "not_found") }
        guard let snapshot else { return .error(503, "not_ready") }
        return Response(status: 200, body: snapshot)
    }
}
