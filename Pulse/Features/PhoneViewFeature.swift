import Foundation
import Observation
import os
import PulseCore
import RemoteLinkCore
import RemoteLinkHost

/// 待发给副屏的最新快照:主线程写,监听队列读。
typealias PhoneViewSnapshotBox = OSAllocatedUnfairLock<Data?>

/// 副屏(phone-view/01,ADR-0014;ADR-0003 MonitorFeature):开关默认关,开着才监听,
/// 每轮把快照交给监听侧。只读现成的轮上下文,不改采样节奏、不另起采集。
@MainActor
@Observable
final class PhoneViewFeature: MonitorFeature {
    static let enabledStorageKey = "phoneView.enabled"
    /// 避开 RemoteSync 的 57290。
    static let port = 57292

    private(set) var isEnabled: Bool
    private(set) var statusText = "未开启"
    /// 配对码文字(含令牌);只在监听中非 nil。
    private(set) var pairingCode: String?

    @ObservationIgnored private let link: HostLink?
    @ObservationIgnored private let snapshot: PhoneViewSnapshotBox
    @ObservationIgnored private let persistEnabled: (Bool) -> Void
    @ObservationIgnored private var observation: Task<Void, Never>?
    /// 启停串成一条链:连点开关时按点击顺序生效。
    @ObservationIgnored private var transition: Task<Void, Never>?

    init(
        link: HostLink?,
        snapshot: PhoneViewSnapshotBox,
        loadEnabled: () -> Bool,
        persistEnabled: @escaping (Bool) -> Void
    ) {
        self.link = link
        self.snapshot = snapshot
        self.persistEnabled = persistEnabled
        isEnabled = loadEnabled()
    }

    /// 预览 / 测试:永远关着,不听任何端口、不碰偏好。
    static func inert() -> PhoneViewFeature {
        PhoneViewFeature(
            link: nil,
            snapshot: PhoneViewSnapshotBox(initialState: nil),
            loadEnabled: { false },
            persistEnabled: { _ in }
        )
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        persistEnabled(enabled)
        apply()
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
        let next = PhoneViewSnapshot.make(
            takenAt: context.takenAt,
            cpuLoad: context.update.systemCPULoad,
            memory: context.update.memory,
            groups: context.groups
        )
        do {
            let data = try next.encoded()
            snapshot.withLock { $0 = data }
        } catch {
            LogService.error("副屏快照编码失败:\(error)", category: "PhoneView")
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
            snapshot.withLock { $0 = nil }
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
