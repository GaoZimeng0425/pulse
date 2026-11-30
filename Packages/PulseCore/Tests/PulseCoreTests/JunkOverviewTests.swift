@testable import PulseCore
import XCTest

/// 清理总览聚合(p6-cleaner/03,纯逻辑):候选 × 活动条目 → 品类聚合行。
/// 夹具 = 丙案 v2 原型那批 2026-11-09 真机探针实测(spec Testing Decisions 拍板):
/// 23 项(dev 8 / browser 3 / app 6 / ai 2 / proj 3 / leftover 1,GB 值照抄原型)
/// + 废纸篓 0.95 GB / 31 项。在用两条:p3(项目产物,safe 档但项目有构建进程)、
/// m1(AI 模型,先检查档且 ollama 在跑)——钉死「在用与档位正交、三段互斥」的口径。
final class JunkOverviewTests: XCTestCase {
    // MARK: 夹具(原型真机数据)

    private let home = "/Users/probe"

    /// 近期活动要对着「现在」算(p7-cleaner/11):固定一个时刻,断言不随跑测试的时间变。
    private let now: TimeInterval = 1_800_000_000
    private let day: TimeInterval = 86400

    /// 原型 GB 值 → 字节(十进制口径,同 PulseFormat.memory;rounded 抵 Double 噪声)。
    private func gb(_ value: Double) -> Int64 {
        Int64((value * 1_000_000_000).rounded())
    }

    private func cand(
        _ path: String,
        group: JunkGroup,
        tier: CleanSafetyTier,
        bytes: Double,
        title: String? = nil,
        projectName: String? = nil
    ) -> JunkCandidate {
        JunkCandidate(
            ruleID: "fixture." + path,
            group: group,
            title: title ?? (path as NSString).lastPathComponent,
            path: path,
            tier: tier,
            bytes: gb(bytes),
            fileCount: 1,
            isPartial: false,
            allReclaimableAccounting: true,
            rationale: "夹具",
            symbolName: "folder",
            projectName: projectName,
            newestChangeEpoch: nil,
            modifiedAtScan: nil,
            // 项目产物的「近期活动」(p7-cleaner/11):这批夹具都是不在近期活动的产物。
            artifactNewestChangeEpoch: group == .projectArtifacts ? now - 30 * day : nil
        )
    }

    /// 23 项候选(路径取原型的真实位置,家目录换成夹具 home)。
    private func fixtureCandidates() -> [JunkCandidate] {
        var items: [JunkCandidate] = []
        // dev 8(全 safe)
        for (name, size) in [
            ("Xcode DerivedData", 0.7), ("_npx", 5.7), ("Homebrew", 1.6), ("registry", 1.8),
            ("uv", 1.6), ("caches", 1.3), ("pnpm", 0.8), ("ms-playwright", 0.6),
        ] {
            items.append(cand(
                "\(home)/Library/Caches/\(name)",
                group: .globalToolCache,
                tier: .safe,
                bytes: size,
                title: name
            ))
        }
        // browser 3(全 safe)
        for (name, size) in [("Arc", 1.7), ("Dia", 0.9), ("com.izual.Easydict", 0.1)] {
            items.append(cand(
                "\(home)/Library/Caches/\(name)",
                group: .browserCache,
                tier: .safe,
                bytes: size,
                title: name
            ))
        }
        // app 6(safe 3 / check 3)
        for (name, size, tier) in [
            ("@zcodedesktop-updater", 0.6, CleanSafetyTier.safe),
            ("com.bytedance.inputmethod.doubaoime", 0.2, CleanSafetyTier.safe),
            ("Logs", 0.1, CleanSafetyTier.safe),
            ("CloudKit", 1.2, CleanSafetyTier.checkFirst),
            ("Citro Labs", 0.3, CleanSafetyTier.checkFirst),
            ("MyGo Music", 0.2, CleanSafetyTier.checkFirst),
        ] {
            items.append(cand(
                "\(home)/Library/Caches-or-Logs/\(name)",
                group: .appCache,
                tier: tier,
                bytes: size,
                title: name
            ))
        }
        // ai 2(check;m1 在用)
        items.append(cand(
            "\(home)/.ollama/models",
            group: .aiModels,
            tier: .checkFirst,
            bytes: 1.1,
            title: "Ollama · 2 个模型"
        ))
        items.append(cand(
            "\(home)/.cache/huggingface",
            group: .aiModels,
            tier: .checkFirst,
            bytes: 0.9,
            title: "HuggingFace 缓存"
        ))
        // proj 3(safe;p3 在用——保护路径是项目目录,不是产物自身)
        items.append(cand(
            "\(home)/Documents/Learn/macos/Vela/.build",
            group: .projectArtifacts,
            tier: .safe,
            bytes: 1.3,
            title: ".build",
            projectName: "Vela"
        ))
        items.append(cand(
            "\(home)/Documents/Learn/macos/Curator/.build",
            group: .projectArtifacts,
            tier: .safe,
            bytes: 0.2,
            title: ".build",
            projectName: "Curator"
        ))
        items.append(cand(
            "\(home)/Documents/Learn/macos/pulse/Packages/PulseCore/.build",
            group: .projectArtifacts,
            tier: .safe,
            bytes: 0.4,
            title: ".build",
            projectName: "pulse"
        ))
        // leftover 1(safe)
        items.append(cand(
            "\(home)/Library/Application Support/OrphanLeftovers",
            group: .uninstallLeftovers,
            tier: .safe,
            bytes: 0.02,
            title: "3 个应用的零星残留"
        ))
        return items
    }

    /// 活动条目:pulse 的 PulseCore 项目有构建进程(保护 p3);ollama 在跑(引用 .ollama/models)。
    private func fixtureActivity() -> [CleanActivityEntry] {
        [
            CleanActivityEntry(path: "\(home)/Documents/Learn/macos/pulse/Packages/PulseCore", reasons: [.build]),
            CleanActivityEntry(path: "\(home)/.ollama/models", reasons: [.referenced]),
        ]
    }

    // MARK: 品类聚合

    /// 六组齐全的夹具:各组总量 / 三段构成 / 条数与原型逐一相符。
    func testFixtureGroupAggregatesMatchPrototype() {
        let overview = JunkOverviewAggregator.overview(
            candidates: fixtureCandidates(),
            activityEntries: fixtureActivity(),
            now: now
        )
        XCTAssertEqual(overview.rows.count, 6)
        // 夹具覆盖的六组按 JunkGroup.allCases 序出六行;系统级 / 安装包夹具里没有候选,
        // 空组不出行(p7-cleaner/01)。
        XCTAssertEqual(
            overview.rows.map(\.group),
            [.globalToolCache, .browserCache, .appCache, .projectArtifacts, .aiModels, .uninstallLeftovers],
            "行序 = JunkGroup.allCases(UI 组序)"
        )

        let dev = overview.row(for: .globalToolCache)
        XCTAssertEqual(dev?.itemCount, 8)
        XCTAssertEqual(dev?.totalBytes, gb(14.1))
        XCTAssertEqual(dev?.safeBytes, gb(14.1))
        XCTAssertEqual(dev?.checkBytes, 0)
        XCTAssertEqual(dev?.inUseBytes, 0)
        XCTAssertEqual(dev?.largestTitle, "_npx")
        XCTAssertEqual(dev?.largestBytes, gb(5.7))

        let browser = overview.row(for: .browserCache)
        XCTAssertEqual(browser?.itemCount, 3)
        XCTAssertEqual(browser?.totalBytes, gb(2.7))
        XCTAssertEqual(browser?.safeBytes, gb(2.7))

        let app = overview.row(for: .appCache)
        XCTAssertEqual(app?.itemCount, 6)
        XCTAssertEqual(app?.totalBytes, gb(2.6))
        XCTAssertEqual(app?.safeBytes, gb(0.9))
        XCTAssertEqual(app?.checkBytes, gb(1.7))
        XCTAssertEqual(app?.inUseBytes, 0)

        // AI 组:m1 先检查档但在用 → 全额进 inuse 段,check 段只剩 m2。
        let ai = overview.row(for: .aiModels)
        XCTAssertEqual(ai?.itemCount, 2)
        XCTAssertEqual(ai?.totalBytes, gb(2.0))
        XCTAssertEqual(ai?.safeBytes, 0)
        XCTAssertEqual(ai?.checkBytes, gb(0.9))
        XCTAssertEqual(ai?.inUseBytes, gb(1.1))

        // 项目产物:p3 是 safe 档但在用(构建进程在项目目录)→ safe 段只计 p1/p2。
        let proj = overview.row(for: .projectArtifacts)
        XCTAssertEqual(proj?.itemCount, 3)
        XCTAssertEqual(proj?.totalBytes, gb(1.9))
        XCTAssertEqual(proj?.safeBytes, gb(1.5))
        XCTAssertEqual(proj?.inUseBytes, gb(0.4))
        XCTAssertEqual(proj?.largestBytes, gb(1.3))

        let leftover = overview.row(for: .uninstallLeftovers)
        XCTAssertEqual(leftover?.itemCount, 1)
        XCTAssertEqual(leftover?.totalBytes, gb(0.02))
        XCTAssertEqual(leftover?.safeBytes, gb(0.02))
    }

    /// 总计(Hero 数据面):三段互斥相加恒等于合计,数字与原型合计一致。
    func testFixtureTotalsAndExclusiveComposition() {
        let overview = JunkOverviewAggregator.overview(
            candidates: fixtureCandidates(),
            activityEntries: fixtureActivity(),
            now: now
        )
        XCTAssertEqual(overview.totalBytes, gb(23.32))
        XCTAssertEqual(overview.safeBytes, gb(19.22))
        XCTAssertEqual(overview.checkBytes, gb(2.6))
        XCTAssertEqual(overview.inUseBytes, gb(1.5))
        XCTAssertEqual(overview.itemCount, 23)
        XCTAssertEqual(overview.totalBytes, overview.safeBytes + overview.checkBytes + overview.inUseBytes)
        // 各行同样满足互斥恒等式(构成条不重不漏的机械保证)。
        for row in overview.rows {
            XCTAssertEqual(row.totalBytes, row.safeBytes + row.checkBytes + row.inUseBytes)
        }
    }

    /// 空组不出行(02 未合时 AI 卡随空组自然不出):缺 browser / ai 的候选 → 只出四行,
    /// 且顺序仍是 JunkGroup.allCases 序。
    func testEmptyGroupsOmittedInCanonicalOrder() {
        let partial = fixtureCandidates().filter { $0.group != .browserCache && $0.group != .aiModels }
        let overview = JunkOverviewAggregator.overview(candidates: partial, activityEntries: [], now: now)
        XCTAssertEqual(
            overview.rows.map(\.group),
            [.globalToolCache, .appCache, .projectArtifacts, .uninstallLeftovers]
        )
        XCTAssertFalse(overview.isEmpty)
        // 全空 → 空 overview(总览页给空态卡)。
        let empty = JunkOverviewAggregator.overview(candidates: [], activityEntries: [], now: now)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(empty.totalBytes, 0)
    }

    /// p7-cleaner/01:系统级、安装包有候选时出卡,排在卸载残留之后(总览卡序 = 组序),
    /// 三段构成照常按档位归段。
    func testSystemLevelAndInstallersRowsFollowLeftovers() {
        let candidates = [
            cand("\(home)/Downloads/Tool.dmg", group: .installers, tier: .checkFirst, bytes: 0.3),
            cand("\(home)/Library/Caches/Orphan", group: .uninstallLeftovers, tier: .safe, bytes: 0.1),
            cand("/Library/Logs/DiagnosticReports/x.ips", group: .systemLevel, tier: .checkFirst, bytes: 0.2),
        ]
        let overview = JunkOverviewAggregator.overview(candidates: candidates, activityEntries: [], now: now)
        XCTAssertEqual(overview.rows.map(\.group), [.uninstallLeftovers, .systemLevel, .installers])
        XCTAssertEqual(overview.row(for: .installers)?.checkBytes, gb(0.3))
        XCTAssertEqual(overview.row(for: .systemLevel)?.largestTitle, "x.ips")
    }

    // MARK: 一键清理安全项

    /// 一键 = 全部 safe 且非在用:先检查档与在用项(safe 的 p3、checkFirst 的 m1)绝不入选,
    /// 且 safe ∩ 非在用 的每一项都在——既不漏杀也不多杀。
    func testSafeAutoSelectionExcludesCheckAndInUse() {
        let candidates = fixtureCandidates()
        let entries = fixtureActivity()
        let selection = JunkOverviewAggregator.safeAutoSelection(
            candidates: candidates,
            activityEntries: entries,
            now: now
        )

        XCTAssertEqual(selection.count, 17)
        XCTAssertEqual(selection.reduce(Int64(0)) { $0 + $1.bytes }, gb(19.22))

        let selectionPaths = Set(selection.map(\.path))
        // 「一键 ∩ {先检查 ∪ 在用} = ∅」
        let checkFirst = candidates.filter { $0.tier == .checkFirst }
        for candidate in checkFirst {
            XCTAssertFalse(selectionPaths.contains(candidate.path), "先检查项不得进入一键:\(candidate.title)")
        }
        XCTAssertFalse(
            selectionPaths.contains("\(home)/Documents/Learn/macos/pulse/Packages/PulseCore/.build"),
            "safe 档但在用的 p3 不得进入一键"
        )
        XCTAssertFalse(selectionPaths.contains("\(home)/.ollama/models"), "先检查且在用的 m1 不得进入一键")
        // 反向:每个 safe 且非在用的项都在(与实现同用组感知口径,含第四路)。
        let expected = candidates.filter { candidate in
            candidate.tier == .safe && CleanInUse.reasons(for: candidate, entries: entries) == nil
        }.map(\.path)
        XCTAssertEqual(selectionPaths, Set(expected))
    }

    /// 第四路真实形状(p6-cleaner/02 合入后的接缝回归):ollama 服务进程 → home 锚
    /// `.aiService` 条目(惰性,条目路径是 home 本身)。组感知聚合必须吃进去——AI 组
    /// 全额进 inuse 段、check 段清零;且不越组(home 锚不得误伤任何他组候选)。
    /// 若退回路径版 reasons(protectingPath:),home 祖先方向天然不命中,此测试即红
    /// ——总览分段会与清单灰行(p6-cleaner/02 组感知)打架。
    func testHomeAnchorAIServiceEntryGraysAIInOverviewOnly() {
        let candidates = fixtureCandidates()
        let entries = [CleanActivityEntry(path: home, reasons: [.aiService])]

        let overview = JunkOverviewAggregator.overview(candidates: candidates, activityEntries: entries, now: now)

        // AI 组:m1 + m2 全额 inuse,三段构成只剩灰段。
        let ai = overview.row(for: .aiModels)
        XCTAssertEqual(ai?.inUseBytes, gb(2.0))
        XCTAssertEqual(ai?.checkBytes, 0)
        XCTAssertEqual(ai?.safeBytes, 0)

        // 不越组:其余各组零在用(夹具里没有别的活动)。按实际出的行遍历——夹具没覆盖的
        // 分组(系统级 / 安装包)无行,不在断言范围内。
        for row in overview.rows where row.group != .aiModels {
            XCTAssertEqual(row.inUseBytes, 0, "home 锚 .aiService 不得越组:\(row.group.title)")
        }

        // 一键:AI 恒先检查本就不入;home 锚不得把任何 safe 项挡在一键外(18 个全选)。
        let selection = JunkOverviewAggregator.safeAutoSelection(
            candidates: candidates,
            activityEntries: entries,
            now: now
        )
        XCTAssertEqual(selection.count, 18)
        XCTAssertTrue(selection.allSatisfy { $0.group != .aiModels })
    }

    /// 无活动源 / 无活动时:safe 档全可选(p3 不再被保护),先检查仍绝不入选。
    func testSafeAutoSelectionWithoutActivityTakesAllSafe() {
        let selection = JunkOverviewAggregator.safeAutoSelection(
            candidates: fixtureCandidates(),
            activityEntries: [],
            now: now
        )
        XCTAssertEqual(selection.count, 18) // 17 + p3
        XCTAssertTrue(selection.allSatisfy { $0.tier == .safe })
        XCTAssertEqual(selection.reduce(Int64(0)) { $0 + $1.bytes }, gb(19.62)) // 19.22 + 0.4
    }

    /// 谓词单出处(p6-review-fixes)「safe ∧ 非在用」四象限真值;组感知第四路照吃
    /// (AI 组若出现 safe 档候选,home 锚 .aiService 也要挡下——与清单灰行同判,
    /// 走谓词不等于退回路径版)。
    func testIsSafeAutoSelectableTruthTable() throws {
        let entries = fixtureActivity() // 保护 p3(safe 在用);m1(check 在用)
        let candidates = fixtureCandidates()
        let p3 = try XCTUnwrap(candidates.first { $0.projectName == "pulse" })
        let m1 = try XCTUnwrap(candidates.first { $0.title == "Ollama · 2 个模型" })
        let anySafe = try XCTUnwrap(candidates.first { $0.group == .globalToolCache })
        let anyCheck = try XCTUnwrap(candidates.first { $0.tier == .checkFirst && $0.group == .appCache })

        XCTAssertTrue(CleanInUse.isSafeAutoSelectable(anySafe, entries: entries, now: now), "safe ∧ 非在用")
        XCTAssertFalse(CleanInUse.isSafeAutoSelectable(p3, entries: entries, now: now), "safe ∧ 在用:挡下")
        XCTAssertFalse(CleanInUse.isSafeAutoSelectable(anyCheck, entries: entries, now: now), "先检查 ∧ 非在用:挡下")
        XCTAssertFalse(CleanInUse.isSafeAutoSelectable(m1, entries: entries, now: now), "先检查 ∧ 在用:挡下")

        let aiSafe = cand("\(home)/.ollama/other-models", group: .aiModels, tier: .safe, bytes: 1)
        XCTAssertFalse(
            CleanInUse.isSafeAutoSelectable(
                aiSafe,
                entries: [CleanActivityEntry(path: home, reasons: [.aiService])],
                now: now
            ),
            "第四路组感知:home 锚 .aiService 也要挡下 AI 组的 safe 档"
        )
        XCTAssertTrue(CleanInUse.isSafeAutoSelectable(aiSafe, entries: [], now: now))
    }

    /// 「safe 合计天然 = 一键可自动勾选的量」:总览 safe 段与一键自同谓词后,这不再
    /// 是注释里的约定而是结构性事实——两处任何一处绕开谓词各自改判,此测即红。
    func testOverviewSafeSegmentEqualsSafeAutoSelection() {
        let candidates = fixtureCandidates()
        let entries = fixtureActivity()
        let overview = JunkOverviewAggregator.overview(candidates: candidates, activityEntries: entries, now: now)
        let selection = JunkOverviewAggregator.safeAutoSelection(
            candidates: candidates,
            activityEntries: entries,
            now: now
        )
        XCTAssertEqual(overview.safeBytes, selection.reduce(Int64(0)) { $0 + $1.bytes })
    }

    // MARK: 全部清单过滤

    /// 过滤纯值:nil = 全量同序;按品类 = 只留该组(顺序不变)。
    func testFilterByGroup() {
        let candidates = fixtureCandidates()
        XCTAssertEqual(JunkOverviewAggregator.filtered(candidates, by: nil).count, 23)
        XCTAssertEqual(JunkOverviewAggregator.filtered(candidates, by: nil), candidates)

        let appOnly = JunkOverviewAggregator.filtered(candidates, by: .appCache)
        XCTAssertEqual(appOnly.count, 6)
        XCTAssertTrue(appOnly.allSatisfy { $0.group == .appCache })
        XCTAssertEqual(
            appOnly.map(\.path),
            candidates.filter { $0.group == .appCache }.map(\.path),
            "过滤不重排,保持清单序"
        )
        XCTAssertEqual(JunkOverviewAggregator.filtered(candidates, by: .aiModels).count, 2)
    }

    /// 废纸篓读数复用 TrashInventory(总览卡数据面;原型夹具 0.95 GB / 31 项)。
    func testTrashInventoryFixtureReading() {
        let inventory = TrashInventory(
            volumes: [TrashInventory.Volume(name: "Macintosh HD", items: 31, bytes: gb(0.95))]
        )
        XCTAssertEqual(inventory.totalItems, 31)
        XCTAssertEqual(inventory.totalBytes, gb(0.95))
        XCTAssertFalse(inventory.isEmpty)
    }
}
