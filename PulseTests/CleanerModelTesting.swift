import Foundation
@testable import Pulse
import PulseCore

/// 测试用工厂(arch-clean/01):参数与 `CleanerModel.init` 同名同序;生产走 Live 采集或会
/// 弹系统管理员密码框的参数(目录枚举 / 已装清点 / 运行中应用 / 废纸篓清点 / 系统级条目
/// 的授权通道)在这里默认给替身——测试不碰本机真 /Applications、系统的工作区应用列表、
/// 真废纸篓、真目录树,也不提权。其余默认与 init 一致。
/// 项目产物内容检查的探测也默认给替身(p7-cleaner/11):测试用的是假路径,真去读盘只会读出
/// 「没查完」,产物全落「先检查」。要测内容检查本身的用例自己传。
@MainActor
extension CleanerModel {
    static func testing(
        exclusions: CleanExclusionsStore = CleanExclusionsStore(load: { [] }, persist: { _ in }),
        scanRoots: CleanScanRootsStore = CleanScanRootsStore(load: { [] }, persist: { _ in }),
        history: CleanHistoryStore? = nil,
        trash: any CleanTrashExecutor,
        systemTrash: any CleanSystemTrashExecutor = FakeCleanSystemTrashExecutor(),
        directoryEnumerator: any CleanDirectoryEnumerator = FakeCleanDirectoryEnumerator(),
        activity: (any CleanActivitySource)? = nil,
        volumeSummaries: (@Sendable () -> [SpaceMapVolumeSummary])? = nil,
        scanCache: CleanScanResultStore? = nil,
        homeDirectory: String = NSHomeDirectory(),
        markerExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        artifactContentProbe: ArtifactContentProbes = .nothingOnDisk,
        installedAppInventory: @escaping @Sendable ([SpaceNode], Bool, String) -> InstalledAppInventory = { _, _, _ in
            .complete([])
        },
        runningApps: @escaping @Sendable () -> [RunningAppIdentity] = { [] },
        trashInventory: @escaping @Sendable () async -> TrashInventory? = { nil },
        aiManifestReader: @escaping (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) },
        scanCancelForceTimeout: TimeInterval = 5,
        runningAppsFreshness: TimeInterval = 1
    ) -> CleanerModel {
        CleanerModel(
            exclusions: exclusions,
            scanRoots: scanRoots,
            history: history,
            trash: trash,
            systemTrash: systemTrash,
            directoryEnumerator: directoryEnumerator,
            activity: activity,
            volumeSummaries: volumeSummaries,
            scanCache: scanCache,
            homeDirectory: homeDirectory,
            markerExists: markerExists,
            artifactContentProbe: artifactContentProbe,
            installedAppInventory: installedAppInventory,
            runningApps: runningApps,
            trashInventory: trashInventory,
            aiManifestReader: aiManifestReader,
            scanCancelForceTimeout: scanCancelForceTimeout,
            runningAppsFreshness: runningAppsFreshness
        )
    }
}
