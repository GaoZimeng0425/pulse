@testable import Pulse
@testable import PulseCore
import XCTest

/// 接缝:AlertCenter 编排(注入假 sender 与时钟)。钉死工单的授权时序与降级:
/// 授权以系统三态为准(没问过 / 已拒绝 / 已授权)——有规则开着而系统没问过
/// 就请求(开规则时或启动时);拒绝后规则照常判定、只走应用内提示;发送前现查
/// 授权(系统设置里打开即生效);resolved 清应用内列表。引擎状态机本身已在
/// AlertEngineTests 钉死,这里只测编排。
@MainActor
final class AlertCenterTests: XCTestCase {
    // MARK: - 测试替身

    /// 假 sender:模拟系统授权三态——请求前为 `status`(默认没问过),请求后按
    /// `grantResult` 落定(系统侧幂等:已落定不再变);`requestFails` 模拟请求
    /// 抛错收场、系统仍没问过;`holdRequests` 让请求挂起到 `releaseRequests()`
    /// (模拟弹窗等用户作答,真机实测可挂 14 小时)。记录请求次数(进入即记)
    /// 与已发通知。锁的临界区收进同步私有方法(锁不可落在 async 词法上下文,
    /// SensorSchedulerTests 的 FakeSleeper 同款纪律)。
    private final class FakeAlertSender: AlertNotificationSending, @unchecked Sendable {
        private let lock = NSLock()
        private var requests = 0
        private var delivered: [AlertNotificationPayload] = []
        private var current: NotificationAuthorization = .notDetermined
        private var held: [CheckedContinuation<Void, Never>] = []
        var grantResult = true
        var requestFails = false
        var holdRequests = false

        var authorizationRequestCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return requests
        }

        var sent: [AlertNotificationPayload] {
            lock.lock()
            defer { lock.unlock() }
            return delivered
        }

        /// 系统侧现状(测试可直接改:模拟用户在系统设置里开关通知)。
        var status: NotificationAuthorization {
            get { lock.lock()
                defer { lock.unlock() }
                return current
            }
            set { lock.lock()
                defer { lock.unlock() }
                current = newValue
            }
        }

        func requestAuthorization() async -> Bool {
            countRequest()
            if holdRequests {
                await withCheckedContinuation { continuation in
                    hold(continuation)
                }
            }
            return settleRequest()
        }

        /// 放行全部挂起中的请求(模拟用户作答)。
        func releaseRequests() {
            lock.lock()
            let continuations = held
            held = []
            lock.unlock()
            continuations.forEach { $0.resume() }
        }

        func authorizationStatus() async -> NotificationAuthorization {
            status
        }

        func authorizationDiagnostics() async -> String {
            "fake"
        }

        func send(_ payload: AlertNotificationPayload) async {
            record(payload)
        }

        func openSystemSettings() {}

        private func countRequest() {
            lock.lock()
            defer { lock.unlock() }
            requests += 1
        }

        private func hold(_ continuation: CheckedContinuation<Void, Never>) {
            lock.lock()
            defer { lock.unlock() }
            held.append(continuation)
        }

        /// 没问过才"弹窗"并按 grantResult 落定;抛错收场则保持没问过;已落定原样返回。
        private func settleRequest() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if current == .notDetermined, !requestFails {
                current = grantResult ? .authorized : .denied
            }
            return current == .authorized
        }

        private func record(_ payload: AlertNotificationPayload) {
            lock.lock()
            defer { lock.unlock() }
            delivered.append(payload)
        }
    }

    /// 注入时钟的可变盒子(@Sendable 闭包经它读当前时刻,测试推进)。
    private final class MutableClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date
        init(_ start: Date) {
            current = start
        }

        var now: Date {
            readNow()
        }

        func advance(_ seconds: TimeInterval) {
            lock.lock()
            defer { lock.unlock() }
            current = current.addingTimeInterval(seconds)
        }

        private func readNow() -> Date {
            lock.lock()
            defer { lock.unlock() }
            return current
        }
    }

    /// 每测独立 suite(ProjectRootsStoreTests 同款)。
    private func makeDefaults() -> UserDefaults {
        let suiteName = "AlertCenterTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        // 本文件测的是系统通知授权/发送链:显式种上系统通知出口(未种时默认取
        // toast 开关的反,而 toast 默认开 → 系统出口会被派生成关)。
        defaults.set(true, forKey: AlertSettingsStore.systemDeliveryStorageKey)
        return defaults
    }

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// 组快照快捷构造。
    private func group(
        _ id: GroupIdentity, name: String = "组", cpu: Double = 0, memoryGB: Double = 0
    ) -> AlertGroupSnapshot {
        AlertGroupSnapshot(
            id: id, name: name, cpuPercent: cpu, memoryBytes: UInt64(memoryGB * 1_073_741_824)
        )
    }

    /// 一轮带进程的主干上下文(AlertCenterToastTests 同款):喂食与归因暂存
    /// 同轮同源——归因出口的用例必须走 onRound,ingestSampling 不更新归因原料。
    private func round(load: Double, processes: [RawProcess]) -> RoundContext {
        let snapshot = ProcessSnapshot(takenAt: Date(), processes: processes)
        var spine = RoundSpine(configuration: GroupingConfiguration(projectRoots: []))
        return spine.advance(SamplingUpdate(
            snapshot: snapshot,
            diff: CPUDiffer.diff(previous: nil, current: snapshot),
            cpu: CPULoadBreakdown(total: load, user: load, system: 0),
            rankings: .empty
        ))
    }

    /// 让 setEnabled 里授权 Task 跑完(同 actor yield 数次足够)。
    private func settle() async {
        for _ in 0 ..< 10 {
            await Task.yield()
        }
    }

    // MARK: - 授权时序

    func testAuthorizationRequestedOnceOnFirstEnable() async {
        let sender = FakeAlertSender()
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )

        center.setEnabled(true, for: .systemLoad)
        await settle()
        XCTAssertEqual(sender.authorizationRequestCount, 1, "首次开启任一规则 → 请求授权")
        XCTAssertTrue(center.notificationsAuthorized)

        // 再开别的规则 / 关了再开:不再请求(系统已落定为已授权)。
        center.setEnabled(true, for: .groupCPU)
        center.setEnabled(false, for: .systemLoad)
        center.setEnabled(true, for: .systemLoad)
        await settle()
        XCTAssertEqual(sender.authorizationRequestCount, 1, "只此一次")
    }

    func testDenialStillEvaluatesAndShowsInAppOnly() async {
        let sender = FakeAlertSender()
        sender.grantResult = false
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )

        center.setEnabled(true, for: .systemLoad)
        await settle()
        XCTAssertTrue(center.authorizationDenied, "拒绝 → 明确降级提示")

        // 规则照常判定:负载 80% 持续过 5 分钟(sustain 300s)→ 触发。
        for _ in 0 ..< 63 {
            center.ingestSampling(systemCPULoad: 80, groups: [])
            clock.advance(5)
        }
        XCTAssertEqual(center.activeAlerts.count, 1, "拒绝授权不影响判定,应用内提示照常")
        XCTAssertEqual(sender.sent.count, 0, "拒绝后不发系统通知")
    }

    /// 2026-10-19 真机:规则早已开着、本地也记过"请求过",系统里却从未登记
    /// (没问过)——旧逻辑据本地标记误判"已拒绝"、永不再问,告警只剩应用内提示。
    /// 现以系统三态为准:启动时没问过且有规则开着 → 补一次真请求。
    func testLaunchWithRulesEnabledButNeverAskedRequestsAuthorization() async {
        let sender = FakeAlertSender()
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { Date() }
        )
        center.store.setEnabled(true, for: .diskAvailable) // 上次会话已开的规则
        await center.refreshAuthorization()
        XCTAssertEqual(sender.authorizationRequestCount, 1, "没问过 + 有规则 → 启动即请求")
        XCTAssertTrue(center.notificationsAuthorized)
        XCTAssertFalse(center.authorizationDenied)
    }

    func testLaunchWithAllRulesDisabledDoesNotPrompt() async {
        // 首开任一规则才请求(spec):全关时启动不弹窗,也不误报拒绝。
        let sender = FakeAlertSender()
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { Date() }
        )
        await center.refreshAuthorization()
        XCTAssertEqual(sender.authorizationRequestCount, 0)
        XCTAssertFalse(center.authorizationDenied, "没问过 ≠ 已拒绝")
    }

    func testSystemDeniedIsReportedWithoutPrompting() async {
        let sender = FakeAlertSender()
        sender.status = .denied
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { Date() }
        )
        center.store.setEnabled(true, for: .diskAvailable)
        await center.refreshAuthorization()
        XCTAssertEqual(sender.authorizationRequestCount, 0, "已拒绝:系统不会再弹窗,不请求")
        XCTAssertTrue(center.authorizationDenied)
    }

    func testSyncOnReturnPicksUpSystemSettingsChangeWithoutPrompting() async {
        // 用户经「打开系统通知设置」入口改完授权、切回 app:同步现状,降级提示
        // 随之消失;同步只读不请求(app 每次回前台都会同步,请求会刷屏日志)。
        let sender = FakeAlertSender()
        sender.status = .denied
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { Date() }
        )
        center.store.setEnabled(true, for: .diskAvailable)
        await center.refreshAuthorization()
        XCTAssertTrue(center.authorizationDenied)

        sender.status = .authorized
        await center.syncAuthorizationStatus()
        XCTAssertTrue(center.notificationsAuthorized)
        XCTAssertFalse(center.authorizationDenied)

        sender.status = .notDetermined
        await center.syncAuthorizationStatus()
        XCTAssertEqual(sender.authorizationRequestCount, 0, "同步从不请求")
    }

    func testEnablingInSystemSettingsTakesEffectOnNextFire() async {
        // 启动时已拒绝;用户随后在系统设置里打开通知——下一次触发即发,无需重启。
        let sender = FakeAlertSender()
        sender.status = .denied
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { Date() }
        )
        center.store.setEnabled(true, for: .diskAvailable)
        await center.refreshAuthorization()
        sender.status = .authorized

        for _ in 0 ..< AlertEngine.minimumConsecutiveEnter {
            center.ingestDisk(availableBytes: 1_073_741_824)
        }
        await settle()
        XCTAssertEqual(sender.sent.count, 1, "发送前现查授权")
        XCTAssertTrue(center.notificationsAuthorized)
        XCTAssertFalse(center.authorizationDenied, "现查结果回写状态,降级提示随之消失")
    }

    /// 每例开着磁盘规则的告警中心(授权相关用例共用)。
    private func diskRuleCenter(_ sender: FakeAlertSender) -> AlertCenter {
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { Date() }
        )
        center.store.setEnabled(true, for: .diskAvailable)
        return center
    }

    /// 磁盘读数连续越阈到触发(无持续时长要求,连续 3 次即入)。
    private func fireDiskAlert(_ center: AlertCenter) {
        for _ in 0 ..< AlertEngine.minimumConsecutiveEnter {
            center.ingestDisk(availableBytes: 1_073_741_824)
        }
    }

    func testConcurrentRequestPathsSendSingleRequest() async {
        // 在途去重:请求挂起(弹窗等作答)期间,启动补请求与再开规则都不重复请求。
        let sender = FakeAlertSender()
        sender.holdRequests = true
        let center = diskRuleCenter(sender)
        let launch = Task { await center.refreshAuthorization() }
        await settle()
        center.setEnabled(true, for: .systemLoad)
        center.setEnabled(true, for: .groupCPU)
        await settle()
        XCTAssertEqual(sender.authorizationRequestCount, 1, "在途期间只此一次")
        sender.releaseRequests()
        await launch.value
        await settle()
        XCTAssertTrue(center.notificationsAuthorized)
    }

    func testFailedRequestKeepsNotDeterminedAndAllowsRetry() async {
        // 请求抛错收场、系统仍没问过:不臆断拒绝,如实标"请求未完成"并允许重试。
        let sender = FakeAlertSender()
        sender.requestFails = true
        let center = diskRuleCenter(sender)
        await center.refreshAuthorization()
        XCTAssertFalse(center.authorizationDenied, "没问过 ≠ 已拒绝")
        XCTAssertTrue(center.authorizationRequestFailed, "请求未完成须可见")

        sender.requestFails = false
        center.retryAuthorization()
        await settle()
        XCTAssertEqual(sender.authorizationRequestCount, 2)
        XCTAssertTrue(center.notificationsAuthorized)
        XCTAssertFalse(center.authorizationRequestFailed, "落定后提示消失")
    }

    func testAlertFiredWhilePromptPendingIsDeliveredOnceGranted() async {
        // 代码审查 HIGH:弹窗等作答期间触发的告警,授权落定后补发——持续性告警
        // 不会再次触发,不补发则整段会话都收不到这条系统通知。
        let sender = FakeAlertSender()
        sender.holdRequests = true
        let center = diskRuleCenter(sender)
        let launch = Task { await center.refreshAuthorization() }
        await settle()
        fireDiskAlert(center)
        await settle()
        XCTAssertEqual(sender.sent.count, 0, "未授权不发")

        sender.releaseRequests()
        await launch.value
        await settle()
        XCTAssertEqual(sender.sent.map(\.identifier), ["diskAvailable|disk"], "授权后补发触发中告警,只补一次")
    }

    func testGrantInSystemSettingsResendsActiveAlertsOnReturn() async {
        // 已拒绝时触发 → 用户经入口去系统设置打开 → 切回 app 同步即补发。
        let sender = FakeAlertSender()
        sender.status = .denied
        let center = diskRuleCenter(sender)
        await center.refreshAuthorization()
        fireDiskAlert(center)
        await settle()
        XCTAssertEqual(sender.sent.count, 0)

        sender.status = .authorized
        await center.syncAuthorizationStatus()
        await settle()
        XCTAssertEqual(sender.sent.count, 1)
        await center.syncAuthorizationStatus()
        await settle()
        XCTAssertEqual(sender.sent.count, 1, "已授权再同步不重复补发")
    }

    func testRevokedInSystemSettingsStopsSending() async {
        let sender = FakeAlertSender()
        sender.status = .authorized
        let center = diskRuleCenter(sender)
        await center.refreshAuthorization()
        sender.status = .denied
        fireDiskAlert(center)
        await settle()
        XCTAssertEqual(sender.sent.count, 0, "系统设置里关掉后不再发")
        XCTAssertTrue(center.authorizationDenied)
    }

    func testAllAlertsFiredInOneRoundAreDelivered() async {
        let sender = FakeAlertSender()
        sender.status = .authorized
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )
        center.store.setEnabled(true, for: .groupCPU)
        center.store.setThreshold(100, for: .groupCPU)
        await center.refreshAuthorization()
        // 两组同轮越阈并持续过 10 分钟 → 同一轮各触发一条。
        for _ in 0 ..< 123 {
            center.ingestSampling(systemCPULoad: 10, groups: [
                group(.app(bundlePath: "/Applications/A.app"), name: "A", cpu: 150),
                group(.app(bundlePath: "/Applications/B.app"), name: "B", cpu: 150),
            ])
            clock.advance(5)
        }
        await settle()
        XCTAssertEqual(Set(sender.sent.map(\.identifier)).count, 2, "同轮两条都送达")
    }

    func testPathsThatMustNotRequest() async {
        // 已拒绝时开规则、关规则都不请求(系统不会再弹窗,请求只会白跑)。
        let sender = FakeAlertSender()
        sender.status = .denied
        let center = diskRuleCenter(sender)
        await center.refreshAuthorization()
        center.setEnabled(true, for: .systemLoad)
        center.setEnabled(false, for: .systemLoad)
        await settle()
        XCTAssertEqual(sender.authorizationRequestCount, 0)
    }

    // MARK: - 已授权:发通知带路由

    func testAuthorizedFireSendsNotificationWithRoute() async {
        let sender = FakeAlertSender()
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )
        await center.refreshAuthorization()
        center.setEnabled(true, for: .systemLoad)
        await settle()

        for _ in 0 ..< 63 {
            center.ingestSampling(systemCPULoad: 80, groups: [])
            clock.advance(5)
        }
        await settle() // 发送是 Task 出口:让它在断言前跑完
        XCTAssertEqual(sender.sent.count, 1)
        XCTAssertEqual(sender.sent.first?.route, .history(.systemLoad), "系统负载 → 历史页(alert-spike-route/02)")
        XCTAssertEqual(sender.sent.first?.identifier, "systemLoad|system")

        // 解除:应用内列表清空(通知本身不撤,系统横幅语义)。
        for _ in 0 ..< 6 {
            center.ingestSampling(systemCPULoad: 10, groups: [])
            clock.advance(5)
        }
        XCTAssertTrue(center.activeAlerts.isEmpty, "resolved 清应用内提示")
    }

    // MARK: - 喂食粘合:磁盘与组

    func testDiskIngestFiresWithStorePolicy() async {
        let sender = FakeAlertSender()
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )
        await center.refreshAuthorization()
        center.setEnabled(true, for: .diskAvailable)
        await settle()

        // 阈值改动即时生效(经 store → 引擎):阈值改成 100GB,19GB 必然越阈。
        center.setThreshold(100 * 1_073_741_824, for: .diskAvailable)
        for _ in 0 ..< 3 {
            center.ingestDisk(availableBytes: 19 * 1_073_741_824)
            clock.advance(30)
        }
        await settle() // 发送是 Task 出口:让它在断言前跑完
        XCTAssertEqual(sender.sent.count, 1)
        // p4-uninstaller/06 Q8:磁盘容量 → 清理页。
        XCTAssertEqual(sender.sent.first?.route, .cleaner, "磁盘容量 → 清理页")
    }

    func testGroupIngestNamesSubjectAndRoutesToCPU() async {
        let sender = FakeAlertSender()
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )
        await center.refreshAuthorization()
        center.setEnabled(true, for: .groupCPU)
        await settle()

        let id = GroupIdentity.app(bundlePath: "/Applications/X.app")
        // preset sustain 600s:时钟快进满足时长。
        for _ in 0 ..< 125 {
            center.ingestSampling(systemCPULoad: 20, groups: [group(id, name: "Xcode", cpu: 320)])
            clock.advance(5)
        }
        await settle() // 发送是 Task 出口:让它在断言前跑完
        XCTAssertEqual(sender.sent.count, 1)
        XCTAssertEqual(sender.sent.first?.route, .cpu, "组 CPU → CPU 页")
        XCTAssertTrue(sender.sent.first?.title.contains("X") ?? false, "通知标题带组名")
    }

    // MARK: - 未开启的规则不评估

    func testNoEvaluationWhenAllRulesDisabled() async {
        let sender = FakeAlertSender()
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )
        await center.refreshAuthorization()
        for _ in 0 ..< 20 {
            center.ingestSampling(systemCPULoad: 100, groups: [group(GroupIdentity.system, cpu: 999, memoryGB: 99)])
            center.ingestDisk(availableBytes: 0)
            clock.advance(300)
        }
        XCTAssertTrue(center.activeAlerts.isEmpty)
        XCTAssertTrue(sender.sent.isEmpty)
    }

    // MARK: - 归因出口(alert-offender-outlets)

    /// 触发 → 系统通知正文点名当轮进程、offenders 字典同步写入;解除 → 两者
    /// 都清。归因口径 = 触发当轮(onRound 暂存,ingestSampling 不更新)。
    func testFiredNotificationBodyNamesOffenderAndOffendersLifecycle() async {
        let sender = FakeAlertSender()
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )
        await center.refreshAuthorization()
        center.setEnabled(true, for: .systemLoad)
        await settle()

        let electron = RawProcess(
            pid: 100, parentPID: 1,
            executablePath: "/usr/local/bin/electron", argv: ["electron"]
        )
        for _ in 0 ..< 3 {
            center.onRound(round(load: 80, processes: [electron]))
            clock.advance(150)
        }
        await settle() // 发送是 Task 出口:让它在断言前跑完

        XCTAssertEqual(sender.sent.count, 1)
        let body = sender.sent[0].body
        XCTAssertTrue(body.contains("最耗 CPU"), "正文带归因引导语,实际:\(body)")
        XCTAssertTrue(body.contains("electron"), "正文点名当轮进程,实际:\(body)")

        let offender = center.offenders["systemLoad|system"]
        XCTAssertNotNil(offender, "fired 时按 offenderKey 写入归因")
        XCTAssertEqual(offender?.entries.map(\.name).first, "electron")

        // 解除:应用内提示与归因一起清(同主体再触发归因是新算的)。
        for _ in 0 ..< 6 {
            center.onRound(round(load: 10, processes: [electron]))
            clock.advance(5)
        }
        XCTAssertTrue(center.activeAlerts.isEmpty, "resolved 清应用内提示")
        XCTAssertTrue(center.offenders.isEmpty, "resolved 清归因缓存")
    }

    // MARK: - 孤儿滞留(alert-spike-route/01)

    /// 一轮带孤儿进程的主干上下文:父 = launchd(1)、非域可执行、无项目根 →
    /// 兜底分类落孤儿进程组(GroupingEngineTests 同款夹具)。
    private func orphanRound(load: Double) -> RoundContext {
        round(load: load, processes: [
            RawProcess(
                pid: 777,
                parentPID: 1,
                executablePath: "/usr/local/bin/node",
                argv: ["node"]
            ),
        ])
    }

    /// 规则关着时孤儿计时照常推进(开关只拦评估不拦计时):关着期间滞留读数
    /// 已在爬升,打开后第 3 轮即按既有滞留时长触发——若计时没跑,开启后还要
    /// 等满一个阈值周期才响。
    func testOrphanLingerTrackerAdvancesWhileRuleDisabled() async {
        let sender = FakeAlertSender()
        let clock = MutableClock(t0)
        let center = AlertCenter(
            store: AlertSettingsStore(defaults: makeDefaults()),
            sender: sender,
            toastSender: InertNemoNotchToastSender(),
            clock: { clock.now }
        )
        center.store.setThreshold(60, for: .orphanLinger)
        // 规则关着喂 15 轮(5s 节奏):滞留计到 70 秒,早已越过 60 秒阈值。
        for _ in 0 ..< 15 {
            center.onRound(orphanRound(load: 10))
            clock.advance(5)
        }
        XCTAssertTrue(center.activeAlerts.isEmpty, "规则关着不评估")
        XCTAssertEqual(sender.sent.count, 0)

        // 打开规则:滞留读数 75/80/85 连续三轮越阈 → 第 3 轮触发(60 秒阈值
        // 无需从开启时刻重爬)。
        center.setEnabled(true, for: .orphanLinger)
        await settle()
        for _ in 0 ..< 3 {
            center.onRound(orphanRound(load: 10))
            clock.advance(5)
        }
        await settle()
        XCTAssertEqual(sender.sent.count, 1, "开启后按既有滞留时长评估,不应再等一个阈值")
        XCTAssertEqual(sender.sent.first?.route, .cpu, "孤儿滞留 → CPU 页")
        XCTAssertEqual(sender.sent.first?.title, "孤儿进程滞留")
        XCTAssertTrue(sender.sent.first?.body.contains("node") ?? false, "正文点名孤儿进程")

        // 触发中不重复发;进程退场(孤儿组消失)→ 应用内提示清除。
        center.onRound(orphanRound(load: 10))
        clock.advance(5)
        center.onRound(round(load: 10, processes: []))
        clock.advance(5)
        await settle()
        XCTAssertEqual(sender.sent.count, 1, "触发中不重复发")
        XCTAssertTrue(center.activeAlerts.isEmpty, "孤儿进程消失即解除")
    }
}
