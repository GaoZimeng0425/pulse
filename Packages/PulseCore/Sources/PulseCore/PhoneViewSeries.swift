import Foundation

// 副屏的走势与仪表读数(phone-view/07)。

/// 整机仪表读数;读不到的项缺省,不拿 0 顶替。
public struct PhoneViewVitals: Codable, Equatable, Sendable {
    public var gpuPercent: Double?
    public var gpuWatts: Double?
    public var totalWatts: Double?
    public var cpuTemperature: Double?
    public var fanRPM: Int?
    public var downBytesPerSecond: Double?
    public var upBytesPerSecond: Double?
    public var diskFreeBytes: Int64?
    public var batteryPercent: Int?
    public var uptimeSeconds: Double?

    public init(
        gpuPercent: Double? = nil,
        gpuWatts: Double? = nil,
        totalWatts: Double? = nil,
        cpuTemperature: Double? = nil,
        fanRPM: Int? = nil,
        downBytesPerSecond: Double? = nil,
        upBytesPerSecond: Double? = nil,
        diskFreeBytes: Int64? = nil,
        batteryPercent: Int? = nil,
        uptimeSeconds: Double? = nil
    ) {
        self.gpuPercent = gpuPercent
        self.gpuWatts = gpuWatts
        self.totalWatts = totalWatts
        self.cpuTemperature = cpuTemperature
        self.fanRPM = fanRPM
        self.downBytesPerSecond = downBytesPerSecond
        self.upBytesPerSecond = upBytesPerSecond
        self.diskFreeBytes = diskFreeBytes
        self.batteryPercent = batteryPercent
        self.uptimeSeconds = uptimeSeconds
    }
}

/// 最近十分钟的走势,只在内存里。
public struct PhoneViewSeries: Equatable, Sendable {
    public static let spacing: TimeInterval = 5
    public static let window: TimeInterval = 600

    public struct Point: Equatable, Sendable {
        public let at: Date
        public let cpuLoad: Double
        public let memoryBytes: UInt64?
        public let downBytesPerSecond: Double?
        public let temperature: Double?
    }

    /// 上线格式:按指标分列;缺读数的点跳过。
    public struct Columns: Codable, Equatable, Sendable {
        public let cpu: [Double]
        public let memory: [Double]
        public let down: [Double]
        public let temperature: [Double]
    }

    public let points: [Point]

    public init(points: [Point] = []) {
        self.points = points
    }

    public func appending(
        at: Date,
        cpuLoad: Double,
        memoryBytes: UInt64?,
        downBytesPerSecond: Double?,
        temperature: Double?
    ) -> PhoneViewSeries {
        // 弹窗开着时一秒一轮;留半秒余量,免得抖动让 5s 的轮次隔一丢一。
        if let last = points.last, at.timeIntervalSince(last.at) < Self.spacing - 0.5 {
            return self
        }
        let point = Point(
            at: at, cpuLoad: cpuLoad, memoryBytes: memoryBytes,
            downBytesPerSecond: downBytesPerSecond, temperature: temperature
        )
        return PhoneViewSeries(points: points.filter { at.timeIntervalSince($0.at) <= Self.window } + [point])
    }

    public var columns: Columns {
        Columns(
            cpu: points.map(\.cpuLoad),
            memory: points.compactMap { point in point.memoryBytes.map { Double($0) } },
            down: points.compactMap(\.downBytesPerSecond),
            temperature: points.compactMap(\.temperature)
        )
    }

    /// 最近 `days` 天的每日 token 合计,从早到晚,缺的天补 0。
    public static func dailyTokens(
        totals: [(day: String, tokens: Int)],
        days: Int,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [Int] {
        let byDay = totals.reduce(into: [String: Int]()) { $0[$1.day, default: 0] += $1.tokens }
        let today = calendar.startOfDay(for: now)
        return (0 ..< days).reversed().map { ago in
            let date = calendar.date(byAdding: .day, value: -ago, to: today)
            return date.flatMap { byDay[AgentUsageWindow.dayKey($0, calendar: calendar)] } ?? 0
        }
    }
}
