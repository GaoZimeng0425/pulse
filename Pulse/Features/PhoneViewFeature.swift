import Foundation
import Observation
import os
import PulseCore
import RemoteLinkCore
import RemoteLinkHost

/// 主线程与监听队列之间的交接:最新快照,以及最近一次被取走的时刻。
struct PhoneViewMailbox {
    var snapshot: Data?
    /// 组名 → base64 PNG 的 JSON。
    var icons: Data?
    var details: Data?
    var servedAt: Date?
}

typealias PhoneViewSnapshotBox = OSAllocatedUnfairLock<PhoneViewMailbox>

/// 副屏(phone-view/01,ADR-0014;ADR-0003 MonitorFeature):开关默认关,开着才监听,
/// 每轮把快照交给监听侧。只读现成的轮上下文,不改采样节奏、不另起采集。
@MainActor
@Observable
final class PhoneViewFeature: MonitorFeature {
    static let enabledStorageKey = "phoneView.enabled"
    static let activityStorageKey = "phoneView.claudeActivity"
    /// 避开 RemoteSync 的 57290。
    static let port = 57292
    static let instanceStorageKey = "phoneView.instanceID"
    /// 副屏每 5s 取一次;超过这个时长没来取就当没人看。
    private static let viewerTimeout: TimeInterval = 15

    private(set) var isEnabled: Bool
    /// 是否在 Claude Code 里装了状态钩子。
    private(set) var showsActivity: Bool
    /// 装 / 卸钩子失败时给设置页的一句话。
    private(set) var activityError: String?
    private(set) var statusText = "未开启"
    /// 配对码文字(含令牌);只在监听中非 nil。
    private(set) var pairingCode: String?

    @ObservationIgnored private let link: HostLink?
    @ObservationIgnored private let snapshot: PhoneViewSnapshotBox
    @ObservationIgnored private let persistEnabled: (Bool) -> Void
    @ObservationIgnored private let instanceID: String
    @ObservationIgnored private let readAgents: () -> (AgentSnapshot, [AgentDailyUsageRow])
    @ObservationIgnored private let readVitals: () -> PhoneViewVitals
    @ObservationIgnored private let readWork: () -> ([DevServerStatus], [AgentProjectUsageRow])
    @ObservationIgnored private let readEnergy: () -> PhoneViewEnergy?
    @ObservationIgnored private let readIcon: (String) -> Data?
    @ObservationIgnored private let readCards: () -> [PhoneViewCard]
    @ObservationIgnored private let readUsage: ([AgentDailyUsageRow]) -> PhoneViewUsage?
    /// bundle 路径 → base64;每个应用只画一次。
    @ObservationIgnored private var iconCache: [String: String] = [:]
    @ObservationIgnored private let readDetails: () async -> PhoneViewDetails?
    /// 慢数据最近一次开算的时刻。
    @ObservationIgnored private var detailsAt: Date?
    @ObservationIgnored private let persistActivity: (Bool) -> Void
    @ObservationIgnored private let installActivity: (Bool) throws -> Void
    @ObservationIgnored private let readActivities: () -> [String: ClaudeActivity]
    @ObservationIgnored private var series = PhoneViewSeries()
    @ObservationIgnored private var observation: Task<Void, Never>?
    /// 启停串成一条链:连点开关时按点击顺序生效。
    @ObservationIgnored private var transition: Task<Void, Never>?

    init(
        link: HostLink?,
        snapshot: PhoneViewSnapshotBox,
        loadEnabled: () -> Bool,
        persistEnabled: @escaping (Bool) -> Void,
        instanceID: String,
        readAgents: @escaping () -> (AgentSnapshot, [AgentDailyUsageRow]),
        readVitals: @escaping () -> PhoneViewVitals = { PhoneViewVitals() },
        readWork: @escaping () -> ([DevServerStatus], [AgentProjectUsageRow]) = { ([], []) },
        readEnergy: @escaping () -> PhoneViewEnergy? = { nil },
        readIcon: @escaping (String) -> Data? = { _ in nil },
        readCards: @escaping () -> [PhoneViewCard] = { [] },
        readUsage: @escaping ([AgentDailyUsageRow]) -> PhoneViewUsage? = { _ in nil },
        readDetails: @escaping () async -> PhoneViewDetails? = { nil },
        loadActivity: () -> Bool = { false },
        persistActivity: @escaping (Bool) -> Void = { _ in },
        installActivity: @escaping (Bool) throws -> Void = { _ in },
        readActivities: @escaping () -> [String: ClaudeActivity] = { [:] }
    ) {
        self.link = link
        self.snapshot = snapshot
        self.persistEnabled = persistEnabled
        self.instanceID = instanceID
        self.readAgents = readAgents
        self.readVitals = readVitals
        self.readWork = readWork
        self.readEnergy = readEnergy
        self.readIcon = readIcon
        self.readCards = readCards
        self.readUsage = readUsage
        self.readDetails = readDetails
        self.persistActivity = persistActivity
        self.installActivity = installActivity
        self.readActivities = readActivities
        showsActivity = loadActivity()
        isEnabled = loadEnabled()
    }

    /// 预览 / 测试:永远关着,不听任何端口、不碰偏好。
    static func inert() -> PhoneViewFeature {
        PhoneViewFeature(
            link: nil,
            snapshot: PhoneViewSnapshotBox(initialState: PhoneViewMailbox()),
            loadEnabled: { false },
            persistEnabled: { _ in },
            instanceID: "inert",
            readAgents: { (.empty, []) }
        )
    }

    /// 最近有没有副屏在取数:会话盘点只在这时为它补做(agent-scan-cost 的可见性闸)。
    var hasViewer: Bool {
        guard isEnabled, let servedAt = snapshot.withLock({ $0.servedAt }) else { return false }
        return Date.now.timeIntervalSince(servedAt) < Self.viewerTimeout
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        persistEnabled(enabled)
        apply()
    }

    func setShowsActivity(_ shows: Bool) {
        do {
            try installActivity(shows)
            showsActivity = shows
            persistActivity(shows)
            activityError = nil
        } catch {
            LogService.error("Claude 状态钩子改写失败:\(error)", category: "PhoneView")
            activityError = "改不动 ~/.claude/settings.json,请检查它是不是合法的 JSON"
        }
    }

    /// 换令牌:以前扫过码的设备全部失效。
    func regenerateToken() {
        guard let link else { return }
        Task {
            do {
                try await link.rotateToken()
                refresh(link.state)
            } catch {
                LogService.error("副屏令牌更换失败:\(error)", category: "PhoneView")
                statusText = "更换令牌失败,旧令牌仍然有效"
            }
        }
    }

    func onRound(_ context: RoundContext) {
        guard isEnabled else { return }
        refreshDetails(at: context.takenAt)
        let (agents, usage) = readAgents()
        let vitals = readVitals()
        let (devServers, projectRows) = readWork()
        series = series.appending(
            at: context.takenAt,
            cpuLoad: context.update.systemCPULoad,
            memoryBytes: context.update.memory?.usedBytes,
            downBytesPerSecond: vitals.downBytesPerSecond,
            temperature: vitals.cpuTemperature
        )
        let next = PhoneViewSnapshot.make(
            takenAt: context.takenAt,
            cpuLoad: context.update.systemCPULoad,
            memory: context.update.memory,
            groups: context.groups,
            agents: agents,
            todayTokens: usage.isEmpty ? nil : AgentUsageWindow.figures(rows: usage, days: 1).todayTotal,
            instanceID: instanceID,
            vitals: vitals,
            series: series,
            dailyTokens: usage.isEmpty ? [] : PhoneViewSeries.dailyTokens(
                totals: usage.map { ($0.day, $0.totalTokens) }, days: 14
            ),
            devServers: devServers,
            projectTokens: PhoneViewWork.todayTokens(rows: projectRows.map { ($0.day, $0.project, $0.totalTokens) }),
            energy: readEnergy(),
            cards: readCards(),
            usage: readUsage(usage),
            activities: showsActivity ? readActivities() : [:]
        )
        do {
            let data = try next.encoded()
            let icons = try JSONEncoder().encode(icons(for: next, groups: context.groups))
            snapshot.withLock {
                $0.snapshot = data
                $0.icons = icons
            }
        } catch {
            LogService.error("副屏快照编码失败:\(error)", category: "PhoneView")
        }
    }

    /// 查历史库与账本,有人看时一分钟一次。
    private func refreshDetails(at now: Date) {
        guard hasViewer, detailsAt.map({ now.timeIntervalSince($0) >= 60 }) ?? true else { return }
        detailsAt = now
        Task {
            guard let details = await readDetails() else { return }
            do {
                let data = try details.encoded()
                snapshot.withLock { $0.details = data }
            } catch {
                LogService.error("副屏历史数据编码失败:\(error)", category: "PhoneView")
            }
        }
    }

    /// 只带上榜的 App 组。
    private func icons(for next: PhoneViewSnapshot, groups: [ProcessGroup]) -> [String: String] {
        let listed = Set((next.cpuGroups + next.memoryGroups).map(\.name))
        return groups.reduce(into: [:]) { result, group in
            guard listed.contains(group.name), let path = group.bundlePath else { return }
            if iconCache[path] == nil {
                iconCache[path] = readIcon(path)?.base64EncodedString()
            }
            result[group.name] = iconCache[path]
        }
    }

    func start(_: MonitorHost) {
        guard let link else { return }
        observation = Task { [weak self] in
            for await state in link.states {
                self?.refresh(state)
            }
        }
        if isEnabled {
            apply()
        }
    }

    func stop() {
        observation?.cancel()
        enqueue { await $0.stop() }
    }

    private func apply() {
        if isEnabled {
            enqueue { await $0.start() }
        } else {
            snapshot.withLock { $0 = PhoneViewMailbox() }
            series = PhoneViewSeries()
            enqueue { await $0.stop() }
        }
    }

    private func enqueue(_ step: @escaping @Sendable (HostLink) async -> Void) {
        guard let link else { return }
        transition = Task { [previous = transition] in
            await previous?.value
            await step(link)
        }
    }

    private func refresh(_ state: HostState) {
        switch state {
        case .stopped:
            statusText = "未开启"
        case let .listening(bindings, _):
            statusText = "正在监听 " + bindings.map { "\($0.endpoint)" }.joined(separator: "、")
        case .unavailable(.noAddress):
            statusText = "没有可用的地址。请连上 Tailscale、飞连或局域网。"
        case .unavailable(.listenFailed):
            statusText = "端口 \(Self.port) 听不了,可能被别的程序占用。"
        case .unavailable(.tokenStore):
            statusText = "令牌读写失败,详见日志。"
        }
        Task { await refreshPairingCode() }
    }

    private func refreshPairingCode() async {
        do {
            pairingCode = try await link?.pairing().map(PairingCode.encode)
        } catch {
            LogService.error("副屏配对码生成失败:\(error)", category: "PhoneView")
            pairingCode = nil
        }
    }
}
