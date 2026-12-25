import Foundation
import PulseCore

/// 主窗口落点(arch-clean/06 自 AlertNotificationRouter 拆出):「下次开主窗口落到哪个 tab /
/// 展开哪张排行卡」的纯状态 + 开窗广播。点通知(Live 的 AlertNotificationRouter)、弹窗
/// 「查看全部」(DashboardView)、菜单栏控制器都经它记落点;常驻视图监听广播调 openWindow。
/// 不碰 AppKit / UserNotifications——激活 app 由 Live 路由器在调用 `land` 前完成。
@MainActor
final class MainWindowLanding {
    /// 开窗广播名:常驻视图监听它调用 openWindow(id: main)。
    nonisolated static let openMainWindowNotification = Notification.Name("pulse.alert.openMainWindow")
    /// userInfo 键 nonisolated:@Sendable 广播观察闭包(MenuBarController)要在隔离域外
    /// 解码落点(值类型局部捕获,AlertRoute.userInfoValue 同式)。
    nonisolated static let tabUserInfoKey = "tab"
    /// 落地即展开的排行卡 id(弹窗「查看全部」,ranking-limit/01)。
    nonisolated static let rankingUserInfoKey = "ranking"
    /// 广播 userInfo 里历史定位请求两半的键(alert-spike-route/02;键名单一出处)。
    nonisolated static let focusMetricUserInfoKey = "focusMetric"
    nonisolated static let focusSecondsUserInfoKey = "focusSeconds"

    /// 落点 tab(主窗口出现/存活时消费并清空;消费方同模块)。
    private(set) var pendingTab: MetricTab?
    /// 落点排行卡(主窗口出现时消费并清空;弹窗「查看全部」冷开窗专用)。
    private(set) var pendingRankingID: String?
    /// 落点历史定位请求(alert-spike-route/02):nil = 本次跳转无历史定位;
    /// 主窗口消费后转交历史模块。
    private(set) var pendingFocus: HistoryFocusRequest?

    init() {}

    /// 主窗口消费落点后清空(避免下次开窗重复跳转)。
    func consumePendingTab() -> MetricTab? {
        defer { pendingTab = nil }
        return pendingTab
    }

    func consumePendingRankingID() -> String? {
        defer { pendingRankingID = nil }
        return pendingRankingID
    }

    func consumePendingFocus() -> HistoryFocusRequest? {
        defer { pendingFocus = nil }
        return pendingFocus
    }

    /// 记落点但不广播:弹窗侧的跳转(「查看全部」/ 底排开窗)自己广播,菜单栏控制器收到
    /// 广播后经此记落点——窗口未建时(冷开窗)onReceive 收不到,主窗口出现再消费才落对页。
    func stash(tab: MetricTab, rankingID: String?, focus: HistoryFocusRequest? = nil) {
        pendingTab = tab
        pendingRankingID = rankingID
        pendingFocus = focus
    }

    /// 主窗口存活时已按广播直接落地,清掉落点——否则下次冷开窗会把这次的落点重放一遍。
    func clearPending() {
        pendingTab = nil
        pendingRankingID = nil
        pendingFocus = nil
    }

    /// 记落点 + 广播开窗(调用方已先激活 app)。
    func land(tab: MetricTab, focus: HistoryFocusRequest? = nil) {
        pendingTab = tab
        pendingFocus = focus
        NotificationCenter.default.post(
            name: Self.openMainWindowNotification,
            object: nil,
            userInfo: Self.broadcastUserInfo(tab: tab, rankingID: nil, focus: focus)
        )
    }

    /// 广播 userInfo 单出处(tab 恒带;排行卡与历史定位按需):DashboardView 与
    /// 本类共用;时刻编 epoch 秒,与通知的触发时刻键同式(alert-spike-route/02)。
    /// nonisolated:NotificationCenter 的 @Sendable 观察闭包(MenuBarController)也要
    /// 取它——纯值编解码,不碰 MainActor 状态。
    nonisolated static func broadcastUserInfo(
        tab: MetricTab, rankingID: String?, focus: HistoryFocusRequest?
    ) -> [String: Any] {
        var info: [String: Any] = [tabUserInfoKey: tab.rawValue]
        if let rankingID {
            info[rankingUserInfoKey] = rankingID
        }
        if let focus {
            info[focusMetricUserInfoKey] = focus.metric.rawValue
            info[focusSecondsUserInfoKey] = focus.moment.timeIntervalSince1970
        }
        return info
    }

    /// 广播 userInfo → 历史定位请求(缺键 / 畸形 = nil,照旧只落 tab)。
    /// nonisolated:同上,广播观察闭包在隔离域外解码。
    nonisolated static func focus(from userInfo: [AnyHashable: Any]) -> HistoryFocusRequest? {
        guard let metricRaw = userInfo[focusMetricUserInfoKey] as? String,
              let metric = HistoryMetricKey(rawValue: metricRaw),
              let seconds = userInfo[focusSecondsUserInfoKey] as? Double
        else { return nil }
        return HistoryFocusRequest(metric: metric, moment: Date(timeIntervalSince1970: seconds))
    }
}
