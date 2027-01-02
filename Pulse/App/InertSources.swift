import CoreAudio
import Darwin
import Foundation
import PulseCore

// MARK: - 惰性源(预览与单测共用)

//
// 每条 OS 接缝的「什么都不做」实现:读数恒缺(nil / 空)、不起子进程、不发信号、
// 不请求通知授权、不碰用户偏好与生产历史库。SystemMonitor 不再带 Live 默认参数
// (默认 `HistoryEngine.openDefault()` 曾让测试 / 预览误连生产库,见 0c892c1),
// 预览与单测经这里显式装配;真实装配只在 `SystemMonitor.live(projectRoots:)`。

/// 出生扫描:没有 pid,也就没有出生(登记只来自采样轮兜底)。
struct InertBirthScanSource: BirthScanSource {
    func pids() -> [pid_t] {
        []
    }

    func birthInfo(for pid: pid_t) -> LineageRegistry.Entry? {
        nil
    }
}

/// 结束进程:绝不发信号;如实回报「进程已退出」(合成进程本就不存在)。
struct InertKillService: KillService {
    func send(signal: Int32, to pid: pid_t) -> KillSignalResult {
        .failed(.noSuchProcess)
    }
}

/// 电池:无内建电池(电池页整页隐藏,与台式机同口径)。
struct InertBatterySource: BatterySource {
    func read() -> BatteryRawReading? {
        nil
    }
}

/// GPU:预览合成读数(固定 42% 利用率 + M4 静态信息,卡面有数好看);
/// 与电池/磁盘的"恒 nil 占位"不同——GPU 卡是常驻轴,预览有真形状更可验。
/// SMC:预览合成读数(派生值/风扇/两条明细,卡面有形状可验;表外键
/// 也带一条,未知组折叠形态可验)。
struct InertSmcSource: SmcSource {
    func read() -> SmcSnapshot? {
        func sp78(_ value: Double) -> [UInt8] {
            let scaled = Int(value * 256)
            return [UInt8((scaled >> 8) & 0xFF), UInt8(scaled & 0xFF)]
        }
        return SmcSnapshot(
            keys: [
                SmcRawKey(key: "Tp01", dataType: "sp78", bytes: sp78(48)),
                SmcRawKey(key: "Tp05", dataType: "sp78", bytes: sp78(52)),
                SmcRawKey(key: "Tg05", dataType: "sp78", bytes: sp78(46)),
                SmcRawKey(key: "Ts0S", dataType: "sp78", bytes: sp78(41)),
                SmcRawKey(key: "TZ99", dataType: "sp78", bytes: sp78(43)),
                SmcRawKey(key: "FNum", dataType: "ui8 ", bytes: [1]),
                SmcRawKey(key: "F0Ac", dataType: "fpe2", bytes: [0x9C, 0x40]),
                SmcRawKey(key: "F0Mn", dataType: "fpe2", bytes: [0x24, 0x40]),
                SmcRawKey(key: "F0Mx", dataType: "fpe2", bytes: [0x66, 0x00]),
            ],
            takenAt: Date()
        )
    }
}

/// 容器:预览合成读数(两台运行 + 一台退出,状态点/CPU/内存列都有形状可验)。
struct InertContainerSource: ContainerSource {
    func read() async -> ContainersReading? {
        ContainersReading(engineReachable: true, containers: [
            ContainerRow(
                id: "a1",
                name: "postgres",
                state: "running",
                image: "postgres:16",
                cpuPercent: 1.8,
                memoryBytes: 312 * 1024 * 1024
            ),
            ContainerRow(
                id: "b2",
                name: "redis",
                state: "running",
                image: "redis:7",
                cpuPercent: 0.4,
                memoryBytes: 28 * 1024 * 1024
            ),
            ContainerRow(id: "c3", name: "old-api", state: "exited", image: "api:0.9"),
        ])
    }
}

/// 蓝牙:预览合成载荷(两台带电量 + 一台未知,三级匹配/去重/排序都有形状可验;
/// 类型两路都有形状:妙控板/QC35 走 CoD,Hack59-2 CoD=0 走 HID usage——实探原值)。
struct InertBluetoothSource: BluetoothSource {
    func readPaired() -> [PairedDeviceStatus]? {
        [
            PairedDeviceStatus(
                name: "子蒙's Magic Trackpad",
                address: "d4-57-63-5d-bf-6b",
                isConnected: true,
                rawRSSI: -58,
                classOfDevice: 0x2594
            ),
            PairedDeviceStatus(
                name: "Bose QC35 II",
                address: "2c-41-a1-c8-c5-01",
                isConnected: false,
                rawRSSI: 0,
                classOfDevice: 0x240418
            ),
            PairedDeviceStatus(name: "Hack59-2", address: "ca-d2-10-9d-83-1e", isConnected: true, rawRSSI: 127),
        ]
    }

    func readHidBatteries() -> [HidBatteryEntry] {
        [HidBatteryEntry(batteryPercent: 41, productName: "子蒙's Magic Trackpad", address: "d4-57-63-5d-bf-6b")]
    }

    func readCachedBatteries() -> [CachedBatteryEntry] {
        [CachedBatteryEntry(batteryPercent: 80, name: "Bose QC35 II", address: "2c:41:a1:c8:c5:01")]
    }

    func readHidUsages() -> [HidUsageEntry] {
        [HidUsageEntry(name: "Hack59-2", address: "ca-d2-10-9d-83-1e", usagePage: 1, usage: 6)]
    }
}

/// 蓝牙授权:预览 / 测试宿主固定态(默认「已授权」),显式请求即刻回调——
/// 不碰蓝牙栈,单测不受本机 TCC 状态影响(CODING_STANDARDS 测试纪律)。
struct InertBluetoothAccessControl: BluetoothAccessControl {
    var state: BluetoothAuthorization = .allowed

    func authorization() -> BluetoothAuthorization {
        state
    }

    func requestAccess(_ completion: @escaping @Sendable () -> Void) {
        completion()
    }
}

/// GATT 探针:预览 / 测试宿主不建连——预览载荷里有缺电量设备(Hack59-2),
/// 用真探针一开闸就会起 CoreBluetooth 扫描(p2-review/02)。
struct InertGattBatteryProbe: GattBatteryProbing {
    func start(wanting _: [String], deliver _: @escaping @Sendable (GattBatteryEntry) -> Void) {}

    func cancel() {}
}

extension BluetoothFeature {
    /// 惰性构造(预览 / 测试宿主):合成源 + 固定已授权 + 惰性探针 + 开关固定开、
    /// 不读不写用户 UserDefaults(TestHostIsolation)——卡面直接呈现设备行,全程
    /// 不碰 IOBluetooth / CoreBluetooth / TCC。
    static func inert() -> BluetoothFeature {
        BluetoothFeature(
            source: InertBluetoothSource(),
            access: InertBluetoothAccessControl(),
            probe: InertGattBatteryProbe(),
            loadEnabled: { true },
            persistEnabled: { _ in }
        )
    }
}

/// 声音:预览合成读数(默认设备 + 42% 音量 + 未静音,卡面有形状可验)。
struct InertSoundSource: SoundSource {
    func read() -> SoundRawReading? {
        SoundRawReading(
            deviceName: "MacBook Pro Speakers",
            volumeScalar: 0.42,
            isMuted: false
        )
    }
}

/// 五路功率:预览合成读数(CPU/GPU/ANE/RAM/SoC 各一瓦数,卡面有形状可验)。
struct InertPowerSource: PowerSource {
    func read() -> PowerRawReading? {
        PowerRawReading(
            channels: [
                PowerChannelSample(name: "CPU Energy", unitLabel: "mJ", rawValue: 1000),
                PowerChannelSample(name: "GPU", unitLabel: "mJ", rawValue: 400),
                PowerChannelSample(name: "ANE", unitLabel: "mJ", rawValue: 60),
                PowerChannelSample(name: "DRAM", unitLabel: "mJ", rawValue: 200),
                PowerChannelSample(name: "SOC_REST", unitLabel: "mJ", rawValue: 90),
            ],
            takenAt: Date()
        )
    }
}

struct InertGpuSource: GpuSource {
    func read() -> GpuRawReading? {
        GpuRawReading(
            deviceUtilizationPercent: 42,
            rendererUtilizationPercent: 38,
            tilerUtilizationPercent: 11,
            allocatedBytes: 2_233_000_000,
            inUseBytes: 1_180_000_000,
            modelName: "Apple M4",
            coreCount: 10
        )
    }
}

/// 磁盘容量:读不到(容量卡整卡占位)。
struct InertDiskCapacitySource: DiskCapacitySource {
    func read() -> DiskCapacityRawReading? {
        nil
    }
}

/// 磁盘吞吐:读不到(速率列占位);节奏取低频档,调度器空转成本最低。
struct InertDiskThroughputSource: DiskThroughputSource {
    func readCounters() -> DiskIOCounters? {
        nil
    }

    var cadenceSeconds: TimeInterval {
        30
    }
}

/// nettop:不起子进程,读数恒缺(网络每进程排行占位)。
struct InertNettopCSVSource: NettopCSVSource {
    func read() async -> String? {
        nil
    }
}

/// launchd plist 目录:一律缺席(不碰磁盘;清单恒为空集,后台服务只剩静态域)。
struct InertLaunchdPlistSource: LaunchdPlistSource {
    func read(directory: String) -> LaunchdPlistDirectoryRead {
        .absent
    }
}

/// dev server 端口扫描:不扫,无监听端口。
struct InertDevServerPortScanner: DevServerPortScanning {
    func listeningPorts(pid: pid_t) -> [UInt16] {
        []
    }
}

/// 全局端口扫描(port-view/01):不扫,空盘点——预览空态观感与真机一致。
struct InertGlobalPortScanner: GlobalPortScanning {
    func listeningPorts(pids: [pid_t]) -> [pid_t: [UInt16]] {
        [:]
    }
}

/// 惰性 AI 助手会话读源(智能体 tab,agent-tab/01):一律空——预览不起文件读,
/// 空态观感与「没有在跑的 agent」一致。
struct InertAgentSessionReader: AgentSessionReading, OpenCodeSessionReading {
    func claudeRegistryFiles() -> [Data] {
        []
    }

    func claudeUsageSnapshotFile() -> Data? {
        nil
    }

    func claudeTranscriptTail(cwd: String, sessionId: String) -> Data? {
        nil
    }

    func claudeSubagentCount(cwd: String, sessionId: String) -> Int {
        0
    }

    func zcodeAgentMetadataCandidates(lookback: TimeInterval, now: Date) -> [ZCodeMetadataCandidate] {
        []
    }

    func zcodeAgentMetadata(atPath path: String) -> Data? {
        nil
    }

    // OpenCode(agent-opencode/01):一律空。
    func opencodeSessions(in directories: [String]) -> [OpenCodeSessionRecord] {
        []
    }

    func opencodeConfigCandidates(cwd: String) -> [OpenCodeConfigFileRef] {
        []
    }

    func opencodeConfigFile(atPath path: String) -> Data? {
        nil
    }
}

/// 惰性每日账本读源(agent-tab/02):一律空——预览不起文件读/不开库,账本
/// 恒空,图表空态观感与「还没数据」一致。
struct InertAgentUsageReader: AgentUsageReading {
    func zcodeUsageSamples(sinceStartedAtMs: Int64?) -> (
        samples: [ZCodeUsageSample], legacySchema: Bool
    ) {
        ([], false)
    }

    func claudeFileInventory() -> [ClaudeFileRef] {
        []
    }

    func readClaudeFileIncremental(
        _ file: ClaudeFileRef,
        checkpoint: (offset: UInt64, prefixSha256: Data)?,
        consume: (_ line: String) -> Void
    ) -> ClaudeFileReadOutcome {
        .unchanged
    }

    func claudeStatsCacheData() -> Data? {
        nil
    }
}

/// 通知发送:系统「还没问过」、从不请求、从不投递。
struct InertAlertNotificationSender: AlertNotificationSending {
    func requestAuthorization() async -> Bool {
        false
    }

    func authorizationStatus() async -> NotificationAuthorization {
        .notDetermined
    }

    func authorizationDiagnostics() async -> String {
        "inert"
    }

    func send(_ payload: AlertNotificationPayload) async {}
    func openSystemSettings() {}
}

extension AlertCenter {
    /// 惰性告警编排:规则全关(预设阈值)、配置不落盘、不碰 UserDefaults、不请求授权。
    static func inert() -> AlertCenter {
        AlertCenter(
            store: AlertSettingsStore(load: { [:] }, persist: { _ in }, loadToastDelivery: { false }),
            sender: InertAlertNotificationSender(),
            toastSender: InertNemoNotchToastSender()
        )
    }
}

// MARK: - 预览装配

extension SystemMonitor {
    /// SwiftUI 预览装配:进程来自调用方的合成源;每核 tick / 内存 / 网络计数取
    /// 只读 Live 源(不写任何东西,总览卡与改造前一样有真读数);其余 OS 接缝全
    /// 惰性(不起 nettop、不扫端口、不发信号、不请求通知授权、不碰用户偏好);
    /// 历史默认内存库(零磁盘副作用,落库与累计读回照常走一遍),绝不开生产库。
    static func preview(
        source: any ProcessSource = SyntheticProcessSource(processes: []),
        projectRoots: [String] = [],
        historyEngine: HistoryEngine? = HistoryEngine(database: try? HistoryDatabase.openInMemory()),
        // 智能体账本读历史库里的已落账数据(离屏走查用真实账本画图;读源仍惰性,不扫描)。
        agentUsageReadsHistory: Bool = false
    ) -> SystemMonitor {
        let history = HistoryFeature(engine: historyEngine)
        return SystemMonitor(
            sources: MonitorSources(
                process: source,
                coreTicks: LiveCoreTickSource(),
                memoryStats: LiveMemoryStatsSource(),
                networkCounters: LiveNetworkCountersSource(),
                heartbeatRelay: HeartbeatRusageRelay(),
                birthScan: InertBirthScanSource(),
                killService: InertKillService()
            ),
            projectRoots: projectRoots,
            features: MonitorFeatures(
                network: NetworkFeature(),
                alerts: .inert(),
                devServers: DevServerFeature(portScanner: InertDevServerPortScanner()),
                ports: PortsFeature(scanner: InertGlobalPortScanner()),
                agentSessions: AgentSessionFeature(reader: InertAgentSessionReader()),
                agentUsage: AgentUsageFeature(
                    reader: InertAgentUsageReader(),
                    store: agentUsageReadsHistory ? history.agentUsageStore : nil,
                    checkpoints: agentUsageReadsHistory ? history.agentCheckpointStore : nil
                ),
                rankings: RankingsFeature(nettopSource: InertNettopCSVSource()),
                history: history,
                disk: DiskFeature(
                    capacitySource: InertDiskCapacitySource(),
                    throughputSource: InertDiskThroughputSource()
                ),
                battery: BatteryFeature(source: InertBatterySource(), wakeups: { nil }),
                gpu: GpuFeature(source: InertGpuSource()),
                power: PowerFeature(source: InertPowerSource(), chipName: HostInfo.current.chipName ?? ""),
                smc: SmcFeature(source: InertSmcSource()),
                sound: SoundFeature(source: InertSoundSource(), wakeups: { nil }),
                appVolume: .inert(),
                bluetooth: .inert(),
                containers: ContainerFeature(source: InertContainerSource()),
                launchdManifest: LaunchdManifestFeature(
                    provider: LaunchdManifestProvider(source: InertLaunchdPlistSource())
                ),
                // 预览:助手缺席 = 空样本(与未安装态同观感)。
                energyImpact: EnergyImpactFeature(fetch: { ([], Date()) }),
                phoneView: .inert()
            )
        )
    }
}

// MARK: - 每应用音量的 Inert 桩(app-volume/01)

/// 预览 / 测试桩:不碰 HAL(引擎绝不进自动化——tap 览权弹窗 + hosted 挂死前科,
/// 见工单 Comments)。空扫描:有输出设备、无音频客户端,卡片走「等待应用播放」空态。
struct InertAppVolumeEngine: AppVolumeEngineProtocol {
    func scan() async -> AppVolumeScan? {
        AppVolumeScan(outputID: 1, outputUID: "inert-output", attributed: [])
    }

    func makePipeline(
        processIDs: [AudioObjectID],
        outputID: AudioObjectID,
        outputUID: String,
        gain: Float
    ) -> AppAudioPipelineProtocol {
        InertAppAudioPipeline(processIDs: processIDs, outputID: outputID, gain: gain)
    }
}

/// 管线桩:永不启动、永不渲染;给预览 / 单测驱动状态用。
final class InertAppAudioPipeline: AppAudioPipelineProtocol, @unchecked Sendable {
    let processIDs: [AudioObjectID]
    let outputID: AudioObjectID
    var renderCallbacks: UInt64 {
        0
    }

    var hasAudioSignal: Bool {
        false
    }

    var isAlive: Bool {
        false
    }

    init(processIDs: [AudioObjectID], outputID: AudioObjectID, gain _: Float) {
        self.processIDs = processIDs
        self.outputID = outputID
    }

    /// 桩不渲染,增益无处可用;保签名只为对齐协议。
    func setGain(_: Float) {}

    func start() throws {}
    func stop() {}
}

extension AppVolumeFeature {
    /// 预览 / 测试构造:Inert 引擎 + 不落盘设置。
    static func inert() -> AppVolumeFeature {
        AppVolumeFeature(
            engine: InertAppVolumeEngine(),
            store: AppVolumeSettingsStore(load: { AppVolumeSettings() }, persist: { _ in }),
            iconProvider: { _ in nil }
        )
    }
}

/// 什么都不发的假 toast sender(预览与 Inert 装配缺省;断言型替身在各自测试文件里)。
struct InertNemoNotchToastSender: NemoNotchToastSending {
    func send(_ payload: NemoNotchToastPayload) async {}
}
