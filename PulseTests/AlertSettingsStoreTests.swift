@testable import Pulse
@testable import PulseCore
import XCTest

/// 接缝:告警规则配置持久层(UserDefaults 注入独立 suite,ProjectRootsStore 同款)。
/// 钉死:预设默认值、编解码往返、缺项/坏数据回落预设、改动即写即生效、
/// isAnyEnabled 的 0→1 迁移(授权时序锚点)。
@MainActor
final class AlertSettingsStoreTests: XCTestCase {
    /// 每测独立的 UserDefaults suite;测试结束清理持久域,不留垃圾 plist。
    private func makeDefaults() -> UserDefaults {
        let suiteName = "AlertSettingsStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        return defaults
    }

    // MARK: - 预设默认值

    func testDefaultsArePresetsAllDisabled() {
        let store = AlertSettingsStore(defaults: makeDefaults())
        for kind in AlertKind.allCases {
            let config = store.config(for: kind)
            XCTAssertEqual(config.isEnabled, false, "\(kind) 默认关闭(首次开启才请求授权的前提)")
            XCTAssertEqual(config.threshold, kind.preset.threshold, "\(kind) 阈值默认 = 预设值")
        }
        XCTAssertFalse(store.isAnyEnabled)
    }

    // MARK: - 改动即写即持久

    func testSetThresholdPersistsAndTakesEffectImmediately() {
        let defaults = makeDefaults()
        let store = AlertSettingsStore(defaults: defaults)

        store.setThreshold(85, for: .systemLoad)

        XCTAssertEqual(store.config(for: .systemLoad).threshold, 85, "内存中即时生效")
        // 重开一读:落盘可恢复(键名即持久化契约)。
        let reloaded = AlertSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.config(for: .systemLoad).threshold, 85)
        // 其余种类不受影响。
        XCTAssertEqual(reloaded.config(for: .groupCPU).threshold, AlertKind.groupCPU.preset.threshold)
    }

    func testSetEnabledPersistsAndDrivesAnyEnabled() {
        let defaults = makeDefaults()
        let store = AlertSettingsStore(defaults: defaults)

        store.setEnabled(true, for: .diskAvailable)
        XCTAssertTrue(store.isAnyEnabled, "0→1 迁移:授权时序的触发点")
        XCTAssertEqual(AlertSettingsStore(defaults: defaults).config(for: .diskAvailable).isEnabled, true)

        store.setEnabled(true, for: .systemLoad)
        store.setEnabled(false, for: .diskAvailable)
        XCTAssertTrue(store.isAnyEnabled, "还有别条开着")
        store.setEnabled(false, for: .systemLoad)
        XCTAssertFalse(store.isAnyEnabled)
    }

    // MARK: - 坏数据防御

    func testCorruptedPayloadFallsBackToPresets() {
        let defaults = makeDefaults()
        defaults.set(Data("not json".utf8), forKey: AlertSettingsStore.storageKey)
        let store = AlertSettingsStore(defaults: defaults)
        XCTAssertEqual(store.config(for: .systemLoad).threshold, AlertKind.systemLoad.preset.threshold)
    }

    // MARK: - 投递出口配置(2026-11-03:单入口适配,出口分流)

    func testSystemDeliveryDefaultsToInverseOfToast() {
        let defaults = makeDefaults()
        // toast 开(默认)且系统键未设 → 系统出口关(开卡不发横幅)。
        var store = AlertSettingsStore(defaults: defaults)
        XCTAssertTrue(store.toastDeliveryEnabled)
        XCTAssertFalse(store.systemDeliveryEnabled)
        // toast 关且系统键未设 → 系统出口开(回到 toast 上线前的老行为)。
        store.setToastDeliveryEnabled(false)
        store = AlertSettingsStore(defaults: defaults)
        XCTAssertFalse(store.toastDeliveryEnabled)
        XCTAssertTrue(store.systemDeliveryEnabled)
    }

    func testSystemDeliveryExplicitKeyWinsAndPersists() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: AlertSettingsStore.systemDeliveryStorageKey)
        var store = AlertSettingsStore(defaults: defaults)
        XCTAssertFalse(store.systemDeliveryEnabled, "显式键优先于派生默认")
        store.setSystemDeliveryEnabled(true)
        XCTAssertTrue(defaults.bool(forKey: AlertSettingsStore.systemDeliveryStorageKey), "显式开关即落盘")
        store = AlertSettingsStore(defaults: defaults)
        XCTAssertTrue(store.systemDeliveryEnabled, "重开 app 后仍读显式值")
    }

    func testUnknownKindsInPayloadAreIgnored() {
        let defaults = makeDefaults()
        // 手写一份带未知 kind 的合法载荷:未知键忽略,已知键保留。
        let payload = """
        {"systemLoad":{"isEnabled":true,"threshold":60},"timeMachineFull":{"isEnabled":true,"threshold":1}}
        """
        defaults.set(Data(payload.utf8), forKey: AlertSettingsStore.storageKey)
        let store = AlertSettingsStore(defaults: defaults)
        XCTAssertEqual(store.config(for: .systemLoad).threshold, 60)
        XCTAssertFalse(store.config(for: .groupCPU).isEnabled, "缺项回落预设")
    }

    /// 存量兼容(alert-spike-route/01):老配置(升级前落盘,无孤儿滞留键)解码后
    /// 该规则为关 + 预设阈值——rawValue 是持久化契约,新 case 天然回落预设。
    func testLegacyPayloadWithoutOrphanLingerFallsBackToPreset() {
        let defaults = makeDefaults()
        // 升级前只有五条规则的载荷(含一条开着 + 一条改过阈值,验证存量不丢)。
        let payload = """
        {"systemLoad":{"isEnabled":true,"threshold":65},"diskAvailable":{"isEnabled":false,"threshold":10737418240}}
        """
        defaults.set(Data(payload.utf8), forKey: AlertSettingsStore.storageKey)
        let store = AlertSettingsStore(defaults: defaults)
        let orphan = store.config(for: .orphanLinger)
        XCTAssertFalse(orphan.isEnabled, "老配置没有这一条 = 关")
        XCTAssertEqual(orphan.threshold, AlertKind.orphanLinger.preset.threshold, "阈值回落预设(1800 秒)")
        XCTAssertEqual(store.config(for: .systemLoad).threshold, 65, "存量配置不受新增 case 影响")
    }
}
