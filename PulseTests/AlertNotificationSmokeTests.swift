@testable import Pulse
@testable import PulseCore
import UserNotifications
import XCTest

/// 接缝:通知发送薄封装(spec 测试决策:OS 边界只冒烟,不深测——文案拼装与
/// 路由解析是纯逻辑在此钉死;真实授权弹窗、系统投递与点开横幅属真机走查,
/// 工单验收"通知授权时序正确(首开才请求)"由真机点击验证)。
final class AlertNotificationSmokeTests: XCTestCase {
    // MARK: - 文案拼装(纯逻辑)

    func testContentBuilderProducesTitleBodyAndRoute() {
        let occurrence = AlertOccurrence(
            kind: .groupCPU,
            subjectKey: "bundle:/Applications/X.app",
            subjectName: "Xcode",
            value: 350,
            firedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let payload = AlertNotificationContent.make(for: occurrence)
        XCTAssertFalse(payload.title.isEmpty)
        XCTAssertFalse(payload.body.isEmpty)
        XCTAssertTrue(payload.title.contains("Xcode"), "组告警标题带组名")
        XCTAssertTrue(payload.body.contains("350"), "正文带触发读数")
        XCTAssertEqual(payload.route, .cpu)
        XCTAssertEqual(payload.identifier, "groupCPU|bundle:/Applications/X.app", "标识 = 种类|主体(重发替换)")
    }

    /// 带归因文案(alert-offender-outlets):CPU/内存类正文追加「引导语(组名):
    /// 进程 读数」串;无归因(默认 .none)保持原文案。
    func testBodyAppendsOffenderNamesWhenAttributed() {
        let occurrence = AlertOccurrence(
            kind: .systemLoad, subjectKey: "system", value: 87,
            firedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let offender = AlertOffenderSummary(
            groupName: "octok",
            entries: [
                AlertOffenderEntry(name: "electron", cpuPercent: 320, memoryBytes: 1000),
                AlertOffenderEntry(name: "node", cpuPercent: 88, memoryBytes: 2000),
            ]
        )
        let body = AlertNotificationContent.body(for: occurrence, offender: offender)
        XCTAssertTrue(body.hasPrefix("系统 CPU 负载"), "原文案在前,实际:\(body)")
        XCTAssertTrue(body.contains("最耗 CPU(octok)"), "引导语带承载组名,实际:\(body)")
        XCTAssertTrue(body.contains("electron 320%"), "点名进程与读数,实际:\(body)")

        // 无归因:磁盘/dev server 不硬造;systemLoad 拿到空归因(极端:采样空转)
        // 也只发原文案。
        XCTAssertEqual(
            AlertNotificationContent.body(for: occurrence, offender: .none),
            "系统 CPU 负载 87%,持续过高。"
        )
    }

    /// 孤儿滞留文案(alert-spike-route/01):标题固定,正文点名进程与滞留时长
    /// (进程名 PulseFormat.processName 口径、时长 PulseFormat.duration 口径)。
    func testOrphanLingerContentText() {
        let occurrence = AlertOccurrence(
            kind: .orphanLinger,
            subjectKey: "orphan|42",
            subjectName: "node",
            value: 2145,
            firedAt: Date(timeIntervalSince1970: 1_000_000)
        )
        let payload = AlertNotificationContent.make(for: occurrence)
        XCTAssertEqual(payload.title, "孤儿进程滞留")
        XCTAssertEqual(payload.body, "「node」已成为孤儿 35 分 45 秒,确认是否还需要。")
        XCTAssertEqual(payload.route, .cpu)
        XCTAssertEqual(payload.identifier, "orphanLinger|orphan|42")
    }

    func testRouteParsingRoundTripAndFallback() {
        let route = AlertNotificationContent.route(
            from: [AlertNotificationContent.routeUserInfoKey: AlertRoute.disk.userInfoValue]
        )
        XCTAssertEqual(route, .disk)

        XCTAssertNil(AlertNotificationContent.route(from: [:]), "缺路由 = nil(只开窗不切页)")
        XCTAssertNil(
            AlertNotificationContent.route(from: [AlertNotificationContent.routeUserInfoKey: "bogus"]),
            "未知路由 = nil"
        )
        // 历史路由(alert-spike-route/02):编码值带锚点指标,解码回到同一指标。
        XCTAssertEqual(
            AlertNotificationContent.route(
                from: [AlertNotificationContent.routeUserInfoKey: AlertRoute.history(.systemLoad).userInfoValue]
            ),
            .history(.systemLoad)
        )
    }

    /// 触发时刻(alert-spike-route/02):有历史锚点的种类载荷带 firedAt 与历史路由;
    /// 其余种类不带。userInfo 编码再解码回到同一时刻;缺键 / 畸形值解析为 nil。
    func testFiredAtCarriedByAnchoredKindsAndRoundTrips() {
        let firedAt = Date(timeIntervalSince1970: 1_000_000)
        let systemLoad = AlertNotificationContent.make(
            for: AlertOccurrence(kind: .systemLoad, subjectKey: "system", value: 87, firedAt: firedAt)
        )
        XCTAssertEqual(systemLoad.route, .history(.systemLoad), "系统负载 → 历史页(锚点指标)")
        XCTAssertEqual(systemLoad.firedAt, firedAt, "载荷带触发时刻")

        let groupCPU = AlertNotificationContent.make(
            for: AlertOccurrence(kind: .groupCPU, subjectKey: "x", subjectName: "X", value: 350, firedAt: firedAt)
        )
        XCTAssertNil(groupCPU.firedAt, "无锚点种类不带触发时刻")

        let info = AlertNotificationContent.userInfo(for: systemLoad)
        XCTAssertEqual(AlertNotificationContent.firedAt(from: info), firedAt, "编码再解码回到同一时刻")
        XCTAssertEqual(AlertNotificationContent.route(from: info), .history(.systemLoad))

        XCTAssertNil(AlertNotificationContent.firedAt(from: [:]), "缺键 = nil")
        XCTAssertNil(
            AlertNotificationContent.firedAt(from: [AlertNotificationContent.firedAtUserInfoKey: "not-a-number"]),
            "畸形值 = nil"
        )
        // 无时刻的载荷不写时刻键(照旧只落 tab)。
        let bare = AlertNotificationPayload(
            identifier: "x", title: "t", body: "b", route: .cpu, firedAt: nil
        )
        XCTAssertNil(
            AlertNotificationContent.firedAt(from: AlertNotificationContent.userInfo(for: bare)),
            "无时刻载荷不编时刻键"
        )
    }

    func testSystemStatusMapsToThreeStates() throws {
        // 显式映射(代码审查 LOW):provisional 静默送达算可发;未知新值按拒绝
        // (不弹窗、不循环请求)。
        XCTAssertEqual(NotificationAuthorization(.authorized), .authorized)
        XCTAssertEqual(NotificationAuthorization(.provisional), .authorized)
        XCTAssertEqual(NotificationAuthorization(.notDetermined), .notDetermined)
        XCTAssertEqual(NotificationAuthorization(.denied), .denied)
        XCTAssertEqual(try NotificationAuthorization(XCTUnwrap(UNAuthorizationStatus(rawValue: 99))), .denied)
    }

    func testSystemNotificationSettingsDeepLinkSelectsThisApp() {
        // 授权被拒后的恢复入口:直达 系统设置 → 通知 → 本 app(?id= 选中 bundle)。
        XCTAssertEqual(
            SystemNotificationSettings.url(bundleIdentifier: "com.gaozimeng.pulse")?.absoluteString,
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.gaozimeng.pulse"
        )
    }

    // MARK: - Live 冒烟

    func testLiveSenderAuthorizationQueryRuns() async {
        // 只读查询(getNotificationSettings),不弹授权窗;返回值本身即真机现状。
        let status = await LiveAlertNotificationSender().authorizationStatus()
        print("[smoke] 通知授权现状: \(status)")
        // 请求授权动作会弹窗,不在冒烟内(真机走查覆盖,工单验收项)。
    }

    func testRouterActivationRecordsPendingTab() {
        // 路由 delegate 的可测切片:激活 → 记落点 → 广播。真实 openWindow 接线
        // 在常驻视图(真机走查),这里钉状态与广播载荷。
        MainActor.assumeIsolated {
            let landing = MainWindowLanding()
            let router = AlertNotificationRouter(landing: landing)
            var received: MetricTab?
            let token = NotificationCenter.default.addObserver(
                forName: MainWindowLanding.openMainWindowNotification,
                object: nil,
                queue: .main
            ) { notification in
                if let raw = notification.userInfo?[MainWindowLanding.tabUserInfoKey] as? String {
                    received = MetricTab(rawValue: raw)
                }
            }
            defer { NotificationCenter.default.removeObserver(token) }

            router.activate(route: .disk, firedAt: nil)

            XCTAssertEqual(landing.pendingTab, .disk, "主窗口出现时消费落点")
            XCTAssertEqual(received, .disk, "广播载荷带 tab")
            XCTAssertNil(landing.consumePendingFocus(), "无历史锚点的跳转不带定位请求")
        }
    }

    /// 历史定位(alert-spike-route/02):路由带锚点指标 + 通知带触发时刻 → 落点
    /// 记下定位请求并随广播带出;不带时刻的通知照旧只落 tab。
    func testRouterActivationCarriesHistoryFocus() {
        MainActor.assumeIsolated {
            let landing = MainWindowLanding()
            let router = AlertNotificationRouter(landing: landing)
            var broadcastFocus: HistoryFocusRequest?
            let token = NotificationCenter.default.addObserver(
                forName: MainWindowLanding.openMainWindowNotification,
                object: nil,
                queue: .main
            ) { notification in
                broadcastFocus = MainWindowLanding.focus(from: notification.userInfo ?? [:])
            }
            defer { NotificationCenter.default.removeObserver(token) }

            let moment = Date(timeIntervalSince1970: 1_000_000)
            router.activate(route: .history(.systemLoad), firedAt: moment)

            XCTAssertEqual(landing.pendingTab, .history)
            XCTAssertEqual(broadcastFocus, HistoryFocusRequest(metric: .systemLoad, moment: moment), "广播带定位请求")
            XCTAssertEqual(
                landing.consumePendingFocus(),
                HistoryFocusRequest(metric: .systemLoad, moment: moment),
                "冷开窗时主窗口出现再消费"
            )
            XCTAssertNil(landing.consumePendingFocus(), "消费后清空")

            // 不带时刻:只落 tab,无定位请求。
            router.activate(route: .history(.systemLoad), firedAt: nil)
            XCTAssertNil(landing.consumePendingFocus(), "没带该键的通知照旧只落 tab")
        }
    }

    /// 落点存取(alert-spike-route/02):stash 带 focus → 消费拿到同一请求、消费后
    /// 清空;clearPending 连带清;不带请求的调用方行为不变。
    func testLandingFocusStashConsumeAndClear() {
        MainActor.assumeIsolated {
            let landing = MainWindowLanding()
            let request = HistoryFocusRequest(metric: .systemLoad, moment: Date(timeIntervalSince1970: 5))

            landing.stash(tab: .history, rankingID: nil, focus: request)
            XCTAssertEqual(landing.consumePendingFocus(), request)
            XCTAssertNil(landing.consumePendingFocus(), "一次性:消费后清空")

            landing.stash(tab: .cpu, rankingID: nil, focus: request)
            landing.clearPending()
            XCTAssertNil(landing.consumePendingFocus(), "clearPending 连带清定位请求")

            // 存量调用方(弹窗「查看全部」)不带 focus:行为不变。
            landing.stash(tab: .cpu, rankingID: "card", focus: nil)
            XCTAssertNil(landing.consumePendingFocus())
            XCTAssertEqual(landing.consumePendingRankingID(), "card")
        }
    }
}
