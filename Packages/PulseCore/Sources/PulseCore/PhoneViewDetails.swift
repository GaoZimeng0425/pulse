import Foundation

// 副屏的慢数据(phone-view/11):历史曲线、用量日历、项目榜单。变化慢、体积大,
// 与 5s 一取的快照分开(GET /v1/details)。

public struct PhoneViewDetails: Codable, Equatable, Sendable {
    public struct Curve: Codable, Equatable, Sendable {
        public let metric: String
        public let range: String
        /// epoch 秒;第 i 个值落在 start + (i+1) * bucket。
        public let start: Int
        public let bucket: Int
        /// nil = 那一段没有记录,留缺不补零。
        public let values: [Double?]
    }

    public struct Day: Codable, Equatable, Sendable {
        /// yyyy-MM-dd。
        public let day: String
        public let total: Int

        public init(day: String, total: Int) {
            self.day = day
            self.total = total
        }
    }

    public struct Project: Codable, Equatable, Sendable {
        public let name: String
        public let total: Int
        /// 比上一个等长窗口的涨跌(0.24 = +24%);无基准 = nil。
        public let delta: Double?
        public let activeDays: Int
        /// "模型 62% · 模型 38%"。
        public let models: String
    }

    private static let projectLimit = 8

    public let curves: [Curve]
    public let calendar: [Day]
    public let week: [Project]
    public let month: [Project]

    public init(curves: [Curve], calendar: [Day], week: [Project], month: [Project]) {
        self.curves = curves
        self.calendar = calendar
        self.week = week
        self.month = month
    }

    public static func curve(_ series: HistorySeries) -> Curve {
        Curve(
            metric: series.metric.rawValue,
            range: series.range.rawValue,
            start: series.startSeconds,
            bucket: series.bucketSeconds,
            values: series.values.map { $0.map { ($0 * 100).rounded() / 100 } }
        )
    }

    public static func calendar(_ totals: [AgentDayTotal]) -> [Day] {
        totals.filter { $0.total > 0 }.map { Day(day: $0.day, total: $0.total) }
    }

    public static func projects(_ summaries: [AgentProjectSummary]) -> [Project] {
        summaries.prefix(projectLimit).map { summary in
            Project(
                name: summary.project,
                total: summary.total,
                delta: summary.delta,
                activeDays: summary.activeDays,
                models: summary.models.map {
                    "\(AgentUsageWindow.modelDisplayName($0.name)) \(Int(($0.share * 100).rounded()))%"
                }.joined(separator: " · ")
            )
        }
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }
}
