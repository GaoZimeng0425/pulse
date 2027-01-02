import Foundation

// 副屏的总览卡与用量卡(phone-view/10):内容在 Mac 端拼好(与 Mac 界面同一份模型),设备只排版。

public struct PhoneViewCard: Codable, Equatable, Sendable {
    /// 与 Mac 细柱图同槽位数。
    public static let trendSlots = 44

    /// 状态标签、指标色点;颜色是 Mac 深色外观下的 #rrggbb。
    public struct Tag: Codable, Equatable, Sendable {
        public let title: String
        public let color: String

        public init(title: String, color: String) {
            self.title = title
            self.color = color
        }
    }

    public struct Stat: Codable, Equatable, Sendable {
        public let label: String
        public let value: String
        public let dot: String?

        public init(label: String, value: String, dot: String?) {
            self.label = label
            self.value = value
            self.dot = dot
        }
    }

    /// 内存构成的一段;只有内存卡带。
    public struct Part: Codable, Equatable, Sendable {
        public let label: String
        public let bytes: Double
        public let text: String
        public let color: String

        public init(label: String, bytes: Double, text: String, color: String) {
            self.label = label
            self.bytes = bytes
            self.text = text
            self.color = color
        }
    }

    public let key: String
    public let title: String
    public let caption: String
    public let value: String
    public let unit: String
    public let chip: Tag?
    public let stats: [Stat]
    public let trend: [Double]
    public let max: Double
    public let parts: [Part]

    public static func make(
        key: String, title: String, caption: String, value: String, unit: String,
        chip: Tag?, stats: [Stat], trend: [Double], max: Double, parts: [Part] = []
    ) -> PhoneViewCard {
        PhoneViewCard(
            key: key, title: title, caption: caption, value: value, unit: unit,
            chip: chip, stats: stats, trend: Array(trend.suffix(trendSlots)), max: max, parts: parts
        )
    }
}

/// 智能体页的数字卡与按天走势。
public struct PhoneViewUsage: Codable, Equatable, Sendable {
    public struct Figure: Codable, Equatable, Sendable {
        public let label: String
        public let value: String
        public let unit: String
        public let note: String
        /// 涨跌色;nil = 次要文字色。
        public let color: String?

        public init(label: String, value: String, unit: String, note: String, color: String?) {
            self.label = label
            self.value = value
            self.unit = unit
            self.note = note
            self.color = color
        }
    }

    public struct Day: Codable, Equatable, Sendable {
        /// MM-DD。
        public let label: String
        public let claude: Int
        public let zcode: Int

        public init(label: String, claude: Int, zcode: Int) {
            self.label = label
            self.claude = claude
            self.zcode = zcode
        }
    }

    public let figures: [Figure]
    public let days: [Day]

    public init(figures: [Figure], days: [Day]) {
        self.figures = figures
        self.days = days
    }
}
