import Foundation
import PulseCore
import RemoteLinkHost

// MARK: - 装配(SystemMonitor 的构造入参与真实装配工厂)

//
// SystemMonitor.init 只收两样东西:主干的采集源(MonitorSources)与功能模块注册列表
// (MonitorFeatures)。各模块在工厂里只用自己的采集源构造,对主干 / 心跳 / 其他模块的
// 影响走 start 时拿到的宿主接口(MonitorHost)——装配不在 init 里两段式接线
// (arch-review-2026-10-18/01 高1)。
// 真实装配 = `SystemMonitor.live`(本文件);预览 = `SystemMonitor.preview`(InertSources)。

/// 主干的 OS 接缝:心跳(进程 / 每核 tick / 内存 / 网络计数)、出生扫描、结束进程。
/// 功能模块自有的源(电池、磁盘、nettop、端口扫描、历史库、通知)随模块在工厂里构造。
struct MonitorSources {
    var process: any ProcessSource
    var coreTicks: any CoreTickSource
    var memoryStats: any MemoryStatsSource
    var networkCounters: any NetworkCountersSource
    /// 心跳中继:Sampler 每轮发布快照,磁盘求和回退源经它取同一趟 rusage
    /// (arch-review-2026-10-18/01 高2)。工厂把同一个中继交给磁盘模块的吞吐源。
    var heartbeatRelay: HeartbeatRusageRelay
    var birthScan: any BirthScanSource
    var killService: any KillService

    /// 全部 Live 源(PulseApp 经 `SystemMonitor.live` 唯一取用)。
    static func live(heartbeatRelay: HeartbeatRusageRelay) -> MonitorSources {
        MonitorSources(
            process: LiveProcessSource(),
            coreTicks: LiveCoreTickSource(),
            memoryStats: LiveMemoryStatsSource(),
            networkCounters: LiveNetworkCountersSource(),
            heartbeatRelay: heartbeatRelay,
            birthScan: LiveBirthScanSource(),
            killService: LiveKillService()
        )
    }
}

/// 功能模块注册列表(ADR-0003 扩展点):视图要直读的模块以具名字段持有,派发一律
/// 按 `registry` 顺序。顺序有意义:网络先落地(徽标与历史同轮);告警先喂本轮采样、
/// dev server 再盘点并广播(与迁移前的喂食次序一致);排行与历史随后。容器与
/// launchd 服务清单模块没有 onRound(纯传感器门控 / 静态清单),放末尾、顺序不敏感。
/// 两份清单(具名字段 × registry)由 MonitorAssemblyTests 钉住防漂移——漏登记
/// = 模块静默失联(2026-10-23 审计低,containers 曾漏登即被该测试揭出)。
/// 新增模块三步:①具名字段 ②登记本数组 ③装配可达性另验——直调源的
/// smoke 不经过这里(2026-10 真案:containers 直调 smoke 全绿但派发不达)。
@MainActor
struct MonitorFeatures {
    let network: NetworkFeature
    let alerts: AlertCenter
    let devServers: DevServerFeature
    let ports: PortsFeature
    let agentSessions: AgentSessionFeature
    let agentUsage: AgentUsageFeature
    let rankings: RankingsFeature
    let history: HistoryFeature
    let disk: DiskFeature
    let battery: BatteryFeature
    let gpu: GpuFeature
    let power: PowerFeature
    let smc: SmcFeature
    let sound: SoundFeature
    let appVolume: AppVolumeFeature
    let bluetooth: BluetoothFeature
    let containers: ContainerFeature
    let launchdManifest: LaunchdManifestFeature
    let energyImpact: EnergyImpactFeature
    let phoneView: PhoneViewFeature

    /// 派发顺序:onRound / 广播 / 可见性 / 传感器登记 / 启停都按它走。
    var registry: [any MonitorFeature] {
        [
            network,
            alerts,
            devServers,
            ports,
            agentSessions,
            agentUsage,
            rankings,
            history,
            disk,
            battery,
            gpu,
            power,
            smc,
            sound,
            appVolume,
            bluetooth,
            containers,
            launchdManifest,
            energyImpact,
            phoneView,
        ]
    }
}

extension SystemMonitor {
    private static func makePhoneView(
        readAgents: @escaping () -> (AgentSnapshot, [AgentDailyUsageRow]),
        readVitals: @escaping () -> PhoneViewVitals,
        readWork: @escaping () -> ([DevServerStatus], [AgentProjectUsageRow]),
        readEnergy: @escaping () -> PhoneViewEnergy?,
        readCards: @escaping () -> [PhoneViewCard],
        readDetails: @escaping () async -> PhoneViewDetails?
    ) -> PhoneViewFeature {
        let snapshot = PhoneViewSnapshotBox(initialState: PhoneViewMailbox())
        let stored = UserDefaults.standard.string(forKey: PhoneViewFeature.instanceStorageKey)
        let instanceID = stored ?? UUID().uuidString
        if stored == nil {
            UserDefaults.standard.set(instanceID, forKey: PhoneViewFeature.instanceStorageKey)
        }
        let tokenURL = URL.applicationSupportDirectory.appending(path: "Pulse/phone-view-token")
        let link = HostLink(
            options: .init(port: PhoneViewFeature.port, name: Host.current().localizedName),
            listeners: PhoneViewListenerFactory(snapshot: snapshot),
            tokens: FileTokenStore(url: tokenURL)
        )
        let activity = ClaudeActivityStore()
        return PhoneViewFeature(
            link: link,
            snapshot: snapshot,
            loadEnabled: { UserDefaults.standard.bool(forKey: PhoneViewFeature.enabledStorageKey) },
            persistEnabled: { UserDefaults.standard.set($0, forKey: PhoneViewFeature.enabledStorageKey) },
            instanceID: instanceID,
            readAgents: readAgents,
            readVitals: readVitals,
            readWork: readWork,
            readEnergy: readEnergy,
            readIcon: PhoneViewIcon.png(bundlePath:),
            readCards: readCards,
            readUsage: PhoneViewCards.usage(rows:),
            readDetails: readDetails,
            loadActivity: { UserDefaults.standard.bool(forKey: PhoneViewFeature.activityStorageKey) },
            persistActivity: { UserDefaults.standard.set($0, forKey: PhoneViewFeature.activityStorageKey) },
            installActivity: { try $0 ? activity.install() : activity.remove() },
            readActivities: activity.read
        )
    }

    /// 真实装配(PulseApp 唯一入口):全部 Live 源 + 应用历史库(打开失败降级为
    /// 无历史,已记日志)+ 标准偏好里的告警设置。
    static func live(projectRoots: [String]) -> SystemMonitor {
        let relay = HeartbeatRusageRelay()
        // 历史模块先建(mcp-eyes/02):告警历史 store 从它取,喂给 AlertCenter。
        let history = HistoryFeature(engine: HistoryEngine.openDefault())
        // Claude / ZCode 的文件读与 OpenCode 的库读同一个读源(agent-opencode/01)。
        let agentSessionReader = LiveAgentSessionReader()
        let agentSessions = AgentSessionFeature(
            reader: agentSessionReader,
            opencodeReader: agentSessionReader,
            gitReader: LiveSessionGitStatusReader()
        )
        let agentUsage = AgentUsageFeature(
            reader: LiveAgentUsageReader(),
            store: history.agentUsageStore,
            checkpoints: history.agentCheckpointStore
        )
        // 副屏只读各模块现成的读数,不改它们的采样节奏(弹窗关着时传感器 30s 一次)。
        let network = NetworkFeature()
        let devServers = DevServerFeature(portScanner: LiveDevServerPortScanner())
        let energyImpact = EnergyImpactFeature(fetch: { try await EnergyHelperClient().fetchLatest() })
        let disk = DiskFeature(
            capacitySource: LiveDiskCapacitySource(),
            throughputSource: LiveDiskThroughputSource.adoptingBestPath(fallbackHeartbeat: relay)
        )
        let battery = BatteryFeature(source: LiveBatterySource(), wakeups: { IOPSWakeupStream.make() })
        let gpu = GpuFeature(source: LiveGpuSource())
        let power = PowerFeature(source: LiveEnergyModelSource(), chipName: HostInfo.current.chipName ?? "")
        let smc = SmcFeature(source: LiveSmcSource())
        // 功耗传感器有时只读到 GPU 一路,那一拍的合计近似 0:沿用上一次读到 CPU 的值。
        var lastTotalWatts: Double?
        // 总览卡要整个 monitor 才拼得出,构造完再回填。
        weak var assembled: SystemMonitor?
        let phoneView = makePhoneView(
            readAgents: { (agentSessions.snapshot, agentUsage.rows) },
            readVitals: {
                if let reading = power.reading, (reading.watts[.cpu] ?? 0) > 0.05 {
                    lastTotalWatts = reading.totalWatts
                }
                return PhoneViewVitals(
                    gpuPercent: gpu.reading?.utilizationPercent,
                    gpuWatts: power.reading?.watts[.gpu],
                    totalWatts: lastTotalWatts,
                    cpuTemperature: smc.reading?.derived.cpuAverage ?? smc.reading?.derived.socAverage,
                    fanRPM: smc.reading?.fastestFan?.rpm,
                    downBytesPerSecond: network.reading?.rates.downBytesPerSecond,
                    upBytesPerSecond: network.reading?.rates.upBytesPerSecond,
                    diskFreeBytes: disk.capacity?.availableForImportantUsageBytes,
                    batteryPercent: battery.reading?.capacityPercent,
                    uptimeSeconds: ProcessInfo.processInfo.systemUptime
                )
            },
            readWork: { (devServers.servers, agentUsage.projectRows) },
            readEnergy: {
                energyImpact.reading.flatMap { reading in
                    PhoneViewEnergy.make(
                        apps: reading.top.map { ($0.name, $0.impact) },
                        agents: reading.agents.map { ($0.agent, $0.impact, $0.processCount) },
                        totalImpact: reading.totalImpact
                    )
                }
            },
            readCards: { assembled.map(PhoneViewCards.overview(monitor:)) ?? [] },
            readDetails: { await PhoneViewCards.details(usage: agentUsage, history: history) }
        )
        agentSessions.externalDemand = { [weak phoneView] in phoneView?.hasViewer ?? false }
        let monitor = SystemMonitor(
            sources: .live(heartbeatRelay: relay),
            projectRoots: projectRoots,
            features: MonitorFeatures(
                network: network,
                alerts: AlertCenter(
                    store: AlertSettingsStore(),
                    sender: LiveAlertNotificationSender(),
                    toastSender: LiveNemoNotchToastSender(),
                    alertHistory: history.alertHistory
                ),
                devServers: devServers,
                ports: PortsFeature(scanner: LiveGlobalPortScanner()),
                agentSessions: agentSessions,
                agentUsage: agentUsage,
                rankings: RankingsFeature(nettopSource: LiveNettopCSVSource()),
                history: history,
                disk: disk,
                battery: battery,
                gpu: gpu,
                power: power,
                smc: smc,
                sound: SoundFeature(source: LiveSoundSource(), wakeups: { CoreAudioWakeupStream.make() }),
                appVolume: AppVolumeFeature(
                    engine: LiveAppVolumeEngine(),
                    store: AppVolumeSettingsStore(),
                    iconProvider: LiveAppVolumeEngine.appIcon(forBundleID:)
                ),
                bluetooth: BluetoothFeature(
                    source: LiveBluetoothSource(),
                    access: LiveBluetoothAccessControl(),
                    probe: GattBatteryProbe(),
                    loadEnabled: { UserDefaults.standard.bool(forKey: BluetoothFeature.enabledStorageKey) },
                    persistEnabled: { UserDefaults.standard.set($0, forKey: BluetoothFeature.enabledStorageKey) }
                ),
                containers: ContainerFeature(source: LiveContainerSource()),
                launchdManifest: LaunchdManifestFeature(
                    provider: LaunchdManifestProvider(source: LiveLaunchdPlistSource())
                ),
                energyImpact: energyImpact,
                phoneView: phoneView
            )
        )
        assembled = monitor
        return monitor
    }
}
