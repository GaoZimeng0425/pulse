@testable import PulseCore
import PulseCoreTestSupport
import XCTest

/// 项目产物的近期活动(p7-cleaner/11):产物自己的目录里最近有没有文件变动。近 7 天有变动、或读不到
/// 变动时间的,不进自动勾选(一键清理安全项、组选、AI 经 MCP 的清理),但档位不变、照样能手动勾。
/// 与在用保护并存:在用看此刻的进程,这里看扫描到的文件时间。
final class ArtifactActivityTests: XCTestCase {
    private typealias Overview = JunkOverviewAggregator

    private let day: TimeInterval = 86400
    private let now: TimeInterval = 1_800_000_000
    private let window = CleanInUse.recentActivityWindow

    private func dir(
        _ name: String,
        under parent: String,
        newest: Double? = nil,
        bytes: Int64 = 0,
        children: [SpaceNode] = []
    ) -> SpaceNode {
        SpaceNode(
            name: name,
            path: parent == "/" ? "/" + name : parent + "/" + name,
            kind: .directory,
            accountedBytes: max(bytes, children.reduce(Int64(0)) { $0 + $1.accountedBytes }),
            newestChangeEpoch: newest,
            children: children
        )
    }

    /// 一个「可安全清理」的项目产物候选:产物自己的最新变动在 `daysAgo` 天前(nil = 读不到变动时间),
    /// 它所在的项目(产物直接父目录那一层)的最新变动在 `projectDaysAgo` 天前。
    private func artifact(
        _ name: String,
        daysAgo: Double?,
        bytes: Int64 = 100,
        project: String = "/dev/proj",
        projectDaysAgo: Double? = 40
    ) -> JunkCandidate {
        JunkCandidate(
            ruleID: "fixture." + name,
            group: .projectArtifacts,
            title: name,
            path: project + "/" + name,
            tier: .safe,
            bytes: bytes,
            fileCount: 1,
            isPartial: false,
            allReclaimableAccounting: true,
            rationale: "夹具",
            symbolName: "folder",
            projectName: project,
            newestChangeEpoch: projectDaysAgo.map { now - $0 * day },
            artifactNewestChangeEpoch: daysAgo.map { now - $0 * day }
        )
    }

    /// 经匹配器:项目源码 40 天前动过;node_modules 里的文件最新的变动在 3 天前(在最深一层)。
    private func matched() throws -> JunkCandidate {
        let project = dir("proj", under: "/dev", newest: now - 40 * day, children: [
            dir("node_modules", under: "/dev/proj", newest: now - 10 * day, bytes: 100, children: [
                dir("leftpad", under: "/dev/proj/node_modules", newest: now - 3 * day, children: [
                    dir("lib", under: "/dev/proj/node_modules/leftpad", newest: now - 20 * day),
                ]),
            ]),
        ])
        let root = dir("dev", under: "/", children: [project])
        let out = ProjectArtifactMatcher.artifacts(
            in: [root], roots: ["/dev"], excludedPathPrefixes: [],
            fileExists: { $0.hasSuffix("/package.json") },
            fileExtensions: { _ in [] },
            contentProbe: .nothingOnDisk
        )
        return try XCTUnwrap(out.first)
    }

    // MARK: 候选带着产物自己的最新变动(项目年龄不受影响)

    func testCandidateCarriesTheArtifactsOwnNewestChange() throws {
        let candidate = try matched()
        XCTAssertEqual(candidate.artifactNewestChangeEpoch, now - 3 * day, "产物子树里文件的最新变动,深处的那层也算")
        XCTAssertEqual(candidate.newestChangeEpoch, now - 40 * day, "项目年龄照旧:产物里的变动一点不计入")
    }

    func testReadsTheSubtreeOnlyThroughTheScanTree() throws {
        // 产物子树一个文件的改动时间都没有(只有空目录):读不到就是 nil,不编一个出来。
        let project = dir("proj", under: "/dev", children: [
            dir("node_modules", under: "/dev/proj", bytes: 100, children: [
                dir("leftpad", under: "/dev/proj/node_modules"),
            ]),
        ])
        let root = dir("dev", under: "/", children: [project])
        let out = ProjectArtifactMatcher.artifacts(
            in: [root], roots: ["/dev"], excludedPathPrefixes: [],
            fileExists: { _ in true }, contentProbe: .nothingOnDisk
        )
        XCTAssertNil(try XCTUnwrap(out.first).artifactNewestChangeEpoch)
    }

    // MARK: 三种状态

    func testActivityStates() {
        XCTAssertEqual(artifact("a", daysAgo: 6).artifactActivity(now: now), .recent)
        XCTAssertEqual(artifact("a", daysAgo: 0).artifactActivity(now: now), .recent, "今天动过")
        XCTAssertEqual(artifact("a", daysAgo: -1).artifactActivity(now: now), .recent, "改动时间在未来(时钟回拨、拷贝保留了时间):按最近的对待")
        XCTAssertEqual(artifact("a", daysAgo: 7).artifactActivity(now: now), .quiet, "恰好满 7 天")
        XCTAssertEqual(artifact("a", daysAgo: 8).artifactActivity(now: now), .quiet)
        XCTAssertEqual(artifact("a", daysAgo: nil).artifactActivity(now: now), .unknown, "读不到变动时间")
        XCTAssertEqual(window, 7 * 86400, "近 7 天")
        // 看两头:产物自己的、和它所在项目的,任一在窗口之内就是近期。
        XCTAssertEqual(artifact("a", daysAgo: 30, projectDaysAgo: 6).artifactActivity(now: now), .recent, "产物旧、项目这几天在动")
        XCTAssertEqual(artifact("a", daysAgo: 30, projectDaysAgo: 8).artifactActivity(now: now), .quiet, "两头都在窗口之外")
        XCTAssertEqual(
            artifact("a", daysAgo: nil, projectDaysAgo: 2).artifactActivity(now: now),
            .recent,
            "读不到产物的时间,但项目在动"
        )
        XCTAssertEqual(
            artifact("a", daysAgo: nil, projectDaysAgo: 60).artifactActivity(now: now),
            .unknown,
            "项目旧、产物的时间读不到:仍按不知道处理"
        )
    }

    /// 票面的目标句「正在做的项目不会被自动勾上」:今天还在改的项目,哪怕依赖是一个月前装的、
    /// 之后没动过,它的产物也不进一键清理——此刻有没有进程开在这个项目里无关(那是在用保护的事)。
    func testAProjectBeingWorkedOnKeepsItsStaleArtifactsOutOfAutoSelection() {
        let staleDeps = artifact("node_modules", daysAgo: 30, projectDaysAgo: 2)
        let idleProject = artifact("node_modules", daysAgo: 30, project: "/dev/idle", projectDaysAgo: 30)
        XCTAssertEqual(
            Overview.safeAutoSelection(candidates: [staleDeps, idleProject], activityEntries: [], now: now).map(\.path),
            [idleProject.path]
        )
        XCTAssertEqual(staleDeps.tier, .safe, "档位不变,只是默认不勾")
        XCTAssertEqual(staleDeps.artifactActivity(now: now).label?.title, "近 7 天有活动", "行上照样标出来,用户知道为什么没被勾")
        // 项目停工满 7 天之后(产物一直没动),就按档位进。
        XCTAssertTrue(CleanInUse.isSafeAutoSelectable(staleDeps, entries: [], now: now + 6 * day))
    }

    /// 行上名称后的小标:近期的与读不到变动时间的各说各的——「未知」不冒充「近期」,
    /// 窗口之外的不出小标。文案在这里定一处,界面照抄。
    func testRowLabelsTellRecentFromUnknown() {
        XCTAssertEqual(artifact("a", daysAgo: 6).artifactActivity(now: now).label?.title, "近 7 天有活动")
        XCTAssertEqual(artifact("a", daysAgo: nil).artifactActivity(now: now).label?.title, "改动时间未知")
        XCTAssertNil(artifact("a", daysAgo: 8).artifactActivity(now: now).label, "窗口之外:不出小标")
        for activity in [ArtifactActivity.recent, .unknown] {
            XCTAssertFalse(activity.label?.help.isEmpty ?? true, "\(activity):小标要带悬停说明")
        }
    }

    /// 「全选」(票 03)落地时要避开的也是同一批:近期的项目产物不在有自动勾选资格的集合里。
    func testRecentArtifactsLeaveTheAutoSelectableSetInEveryGroup() {
        let recent = artifact("recent", daysAgo: 1)
        let quiet = artifact("quiet", daysAgo: 30)
        let all = [recent, quiet]
        XCTAssertEqual(
            all.filter { CleanInUse.isSafeAutoSelectable($0, entries: [], now: now) }.map(\.path),
            [quiet.path]
        )
        XCTAssertEqual(all.map(\.tier), [.safe, .safe], "两者的档位一样:区别只在能不能自动勾")
    }

    func testOnlyProjectArtifactsHaveRecentActivity() {
        // 别的分组(全局缓存这类)没有「产物自己的变动」这个概念:不受这条规则影响。
        let cache = JunkCandidate(
            ruleID: "fixture.Homebrew", group: .globalToolCache, title: "Homebrew",
            path: "/Users/me/Library/Caches/Homebrew",
            tier: .safe, bytes: 1, fileCount: 1, isPartial: false, allReclaimableAccounting: true,
            rationale: "夹具", symbolName: "folder"
        )
        XCTAssertNil(cache.artifactNewestChangeEpoch)
        XCTAssertEqual(cache.artifactActivity(now: now), .quiet)
        XCTAssertTrue(CleanInUse.isSafeAutoSelectable(cache, entries: [], now: now))
    }

    /// 「所在的项目」是产物的直接父目录那一层(与清单归组、在用保护同一个口径):monorepo 里只改了
    /// 仓库根、没动子包,子包下的产物不因此算近期。这是既有口径带来的落差,摆在这里让人看见——
    /// 要按整个仓库算,得先找到仓库根,那是另一个改动。
    func testTheProjectIsTheDirectParentNotTheWholeRepository() throws {
        func web(_ projectNewest: Double) -> SpaceNode {
            dir("repo", under: "/dev", newest: now - 1 * day, children: [
                dir("apps", under: "/dev/repo", children: [
                    dir("web", under: "/dev/repo/apps", newest: projectNewest, children: [
                        dir("node_modules", under: "/dev/repo/apps/web", newest: now - 30 * day, bytes: 100),
                    ]),
                ]),
            ])
        }
        func activity(of project: SpaceNode) throws -> ArtifactActivity {
            let out = ProjectArtifactMatcher.artifacts(
                in: [dir("dev", under: "/", children: [project])], roots: ["/dev"], excludedPathPrefixes: [],
                fileExists: { $0.hasSuffix("/package.json") },
                fileExtensions: { _ in [] },
                contentProbe: .nothingOnDisk
            )
            return try XCTUnwrap(out.first).artifactActivity(now: now)
        }
        XCTAssertEqual(try activity(of: web(now - 40 * day)), .quiet, "仓库根昨天动过、子包没动:不算近期(已知的落差)")
        XCTAssertEqual(try activity(of: web(now - 2 * day)), .recent, "子包自己前几天动过:算近期")
    }

    // MARK: 自动勾选资格(单出处 CleanInUse.isSafeAutoSelectable)

    /// 票面验收 3:6 天前有活动的产物不进一键清理;8 天前的按档位进。
    func testRecentActivityKeepsSafeArtifactsOutOfAutoSelection() {
        let recent = artifact("recent", daysAgo: 6)
        let unknown = artifact("unknown", daysAgo: nil)
        let quiet = artifact("quiet", daysAgo: 8)
        XCTAssertEqual(
            Overview.safeAutoSelection(candidates: [recent, unknown, quiet], activityEntries: [], now: now).map(\.path),
            [quiet.path]
        )
        XCTAssertEqual(recent.tier, .safe, "档位不变:只是默认不勾,不是「先检查」")
        XCTAssertFalse(CleanInUse.isSafeAutoSelectable(recent, entries: [], now: now))
        XCTAssertFalse(CleanInUse.isSafeAutoSelectable(unknown, entries: [], now: now), "读不到变动时间:按最近的对待")
        XCTAssertTrue(CleanInUse.isSafeAutoSelectable(quiet, entries: [], now: now))
    }

    /// 票面验收 4:在用判定照旧生效,与近 7 天规则并存不冲突。
    func testInUseGuardAndRecentActivityCoexist() {
        let entries = [CleanActivityEntry(path: "/dev/proj", reasons: [.terminal])]
        let oldButInUse = artifact("old-in-use", daysAgo: 30, project: "/dev/proj")
        let recentIdle = artifact("recent-idle", daysAgo: 2, project: "/dev/other")
        let oldIdle = artifact("old-idle", daysAgo: 30, project: "/dev/third")
        XCTAssertEqual(
            Overview.safeAutoSelection(
                candidates: [oldButInUse, recentIdle, oldIdle],
                activityEntries: entries,
                now: now
            ).map(\.path),
            [oldIdle.path],
            "在用的、近期的都不进;又旧又不在用的才进"
        )
        XCTAssertEqual(CleanInUse.reasons(for: recentIdle, entries: entries), nil, "近期活动不是在用:在用判定本身不变")
        XCTAssertEqual(CleanInUse.reasons(for: oldButInUse, entries: entries), [.terminal])
        // 近期的产物过了一个月再看,就按档位进——资格随时间现算,不是扫描时定死的。
        XCTAssertTrue(CleanInUse.isSafeAutoSelectable(recentIdle, entries: entries, now: now + 31 * day))
    }

    /// 总览三段仍然互斥:近期的安全档产物不进绿段(绿段 = 一键可勾的量),落进黄段,不占在用的灰段。
    func testOverviewCountsRecentArtifactsOutsideTheSafeSegment() {
        let recent = artifact("recent", daysAgo: 6, bytes: 300)
        let unknown = artifact("unknown", daysAgo: nil, bytes: 200)
        let quiet = artifact("quiet", daysAgo: 8, bytes: 100)
        let inUse = artifact("in-use", daysAgo: 30, bytes: 50, project: "/dev/busy")
        let entries = [CleanActivityEntry(path: "/dev/busy", reasons: [.build])]
        let candidates = [recent, unknown, quiet, inUse]

        let overview = Overview.overview(candidates: candidates, activityEntries: entries, now: now)
        let row = overview.row(for: .projectArtifacts)
        XCTAssertEqual(row?.safeBytes, 100)
        XCTAssertEqual(row?.checkBytes, 500, "近期的与读不到变动时间的都算「要看一眼才能勾」的量")
        XCTAssertEqual(row?.inUseBytes, 50)
        XCTAssertEqual(row?.totalBytes, 650)
        XCTAssertEqual(
            overview.safeBytes,
            Overview.safeAutoSelection(candidates: candidates, activityEntries: entries, now: now)
                .reduce(Int64(0)) { $0 + $1.bytes }
        )
    }

    /// 手动勾的不受这条限制:勾选态 → 确认清单照常带上近期的产物(规则只管「自动勾」)。
    func testHandPickedRecentArtifactStillGoesIntoThePlan() {
        let recent = artifact("recent", daysAgo: 1)
        var selection = JunkSelection()
        selection.set(recent, selected: true)
        XCTAssertEqual(
            CleanPlan.make(selection: selection, candidates: [recent], excludedPathPrefixes: []).items.map(\.path),
            [recent.path]
        )
    }

    /// AI 经 MCP 发起清理:求交的也是「自动勾选资格」,近期的产物原样退回、不执行。
    func testMcpMatchingKeepsRecentArtifactsOut() {
        let recent = artifact("recent", daysAgo: 3)
        let quiet = artifact("quiet", daysAgo: 20)
        let result = McpCleanMatching.match(
            requestedPaths: [recent.path, quiet.path], candidates: [recent, quiet], activityEntries: [], now: now
        )
        XCTAssertEqual(result.matched.map(\.path), [quiet.path])
        XCTAssertEqual(result.unrecognized, [recent.path])
    }
}
