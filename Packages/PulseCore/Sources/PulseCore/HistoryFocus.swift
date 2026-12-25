import Foundation

// MARK: - 告警 → 历史尖峰定位(alert-spike-route/02,纯值)

// 点告警通知直达历史尖峰的跨缝载荷与映射:锚点指标由告警种类声明
// (AlertKind.historyAnchorMetric),触发时刻随通知 userInfo 到达,经
// MainWindowLanding 落点转交历史模块;历史页据此切指标 / 范围,并在曲线上
// 置顶该时刻的读数(置顶桶吸附见 HistoryCurveHover.pinnedBucketIndex)。

/// 历史定位请求:历史页指标 + 告警触发时刻(置顶读数钉在哪)。纯值,
/// 通知 userInfo / 落点广播 / 历史模块三处传递同一份。
public struct HistoryFocusRequest: Equatable, Sendable {
    /// 定位的曲线指标。
    public let metric: HistoryMetricKey
    /// 告警触发时刻(取 `AlertOccurrence.firedAt`,不是越阈起点:越阈起点引擎
    /// 没有对外暴露,且触发时刻一定在近 1 小时窗内,票面记档)。
    public let moment: Date

    public init(metric: HistoryMetricKey, moment: Date) {
        self.metric = metric
        self.moment = moment
    }
}

public extension HistoryRange {
    /// 能装下该时刻的最小范围(alert-spike-route/02):窗 = [now − span, now] 左闭
    /// 右开(与 bounds 的查询界一致),恰在左边界算装下;早于 30 天也落 30 天
    /// ——置顶点不在窗内就不画,不为装下更早的时刻抬档;时刻晚于 now(时钟偏差)
    /// 的 elapsed 钳 0,按最近一档处理。
    static func minimal(containing moment: Date, now: Date) -> HistoryRange {
        let elapsed = max(0, now.timeIntervalSince(moment))
        if elapsed <= TimeInterval(HistoryRange.hour1.spanSeconds) { return .hour1 }
        if elapsed <= TimeInterval(HistoryRange.day1.spanSeconds) { return .day1 }
        if elapsed <= TimeInterval(HistoryRange.days7.spanSeconds) { return .days7 }
        return .days30
    }
}
