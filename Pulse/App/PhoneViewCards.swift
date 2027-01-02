import AppKit
import PulseCore
import SwiftUI

/// 把 Mac 总览卡与智能体数字卡折成副屏快照里的内容:数值与文案同一出处。
@MainActor
enum PhoneViewCards {
    static func overview(monitor: SystemMonitor) -> [PhoneViewCard] {
        let model = DashboardModel(monitor: monitor)
        var cards = [
            card("cpu", model.cpuModel),
            card("memory", model.memoryModel, parts: memoryParts(monitor.memory)),
            card("gpu", model.gpuModel),
            card("disk", model.diskModel),
            card("network", model.networkModel),
        ]
        if monitor.features.battery.reading != nil {
            cards.append(card("battery", model.batteryModel))
        }
        return cards
    }

    static func usage(rows: [AgentDailyUsageRow]) -> PhoneViewUsage? {
        guard !rows.isEmpty else { return nil }
        let figures = AgentUsageWindow.figures(rows: rows, days: 7)
        let today = delta("较昨日", figures.todayDelta)
        let week = delta("较上周", figures.windowDelta)
        return PhoneViewUsage(
            figures: [
                figure("今日消耗", figures.todayTotal, note: today.note, color: today.color),
                figure("7 天合计", figures.windowTotal, note: week.note, color: week.color),
                figure(
                    "日均(7 天)", figures.windowAverage,
                    note: "峰值 \(agentTokenText(figures.windowPeak))/天", color: nil
                ),
            ],
            days: AgentUsageWindow.dayTotals(rows: rows, days: 7).map {
                // day 是 yyyy-MM-dd。
                PhoneViewUsage.Day(label: String($0.day.suffix(5)), claude: $0.claudeTotal, zcode: $0.zcodeTotal)
            }
        )
    }

    static func details(usage: AgentUsageFeature, history: HistoryFeature) async -> PhoneViewDetails {
        let rows = usage.rows
        let projectRows = usage.projectRows
        let modelRows = usage.modelRows
        var curves: [PhoneViewDetails.Curve] = []
        for metric: HistoryMetricKey in [.systemLoad, .memory, .network, .disk, .temperature] {
            for range in HistoryRange.allCases {
                if let series = await history.series(metric: metric, range: range) {
                    curves.append(PhoneViewDetails.curve(series))
                }
            }
        }
        func ranking(days: Int) -> [PhoneViewDetails.Project] {
            PhoneViewDetails.projects(
                AgentUsageWindow.projects(projectRows: projectRows, modelRows: modelRows, days: days)
            )
        }
        return PhoneViewDetails(
            curves: curves,
            calendar: PhoneViewDetails.calendar(AgentUsageWindow.dayTotals(rows: rows, days: 365)),
            week: ranking(days: 7),
            month: ranking(days: 30)
        )
    }

    private static func memoryParts(_ memory: MemoryBreakdown?) -> [PhoneViewCard.Part] {
        guard let memory else { return [] }
        return MemoryCompositionKey.allCases.map { key in
            let bytes = memory.bytes(for: key)
            return PhoneViewCard.Part(
                label: key.title, bytes: Double(bytes),
                text: PulseFormat.systemMemory(bytes), color: hex(key.color)
            )
        }
    }

    private static func card(
        _ key: String, _ model: MetricCardModel, parts: [PhoneViewCard.Part] = []
    ) -> PhoneViewCard {
        .make(
            key: key, title: model.title, caption: model.caption,
            value: model.figureValue, unit: model.figureUnit,
            chip: model.chip.map { PhoneViewCard.Tag(title: $0.title, color: hex($0.tint)) },
            stats: model.stats.map {
                PhoneViewCard.Stat(label: $0.label, value: $0.value, dot: $0.dot.map(hex))
            },
            trend: model.trend, max: model.domainMax, parts: parts
        )
    }

    private static func figure(_ label: String, _ tokens: Int, note: String, color: String?) -> PhoneViewUsage.Figure {
        let parts = agentTokenFigure(tokens)
        return PhoneViewUsage.Figure(label: label, value: parts.value, unit: parts.unit, note: note, color: color)
    }

    private static func delta(_ label: String, _ ratio: Double?) -> (note: String, color: String?) {
        guard let ratio else { return ("\(label) —", nil) }
        let percent = Int((abs(ratio) * 100).rounded())
        if ratio > 0 { return ("▲ \(label) +\(percent)%", hex(Surface.positive)) }
        if ratio < 0 { return ("▼ \(label) -\(percent)%", hex(Surface.negative)) }
        return ("\(label) 持平", nil)
    }

    /// 副屏固定深色,按深色外观取色。
    private static func hex(_ color: Color) -> String {
        var result = "#98989d"
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            result = String(
                format: "#%02x%02x%02x",
                Int((srgb.redComponent * 255).rounded()),
                Int((srgb.greenComponent * 255).rounded()),
                Int((srgb.blueComponent * 255).rounded())
            )
        }
        return result
    }
}
