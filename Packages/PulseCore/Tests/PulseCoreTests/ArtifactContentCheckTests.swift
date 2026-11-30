@testable import PulseCore
import PulseCoreTestSupport
import XCTest

/// 项目产物的内容检查(p7-cleaner/11):名字对上了还要看内容——三类拒绝(被仓库跟踪的文件、
/// 嵌套的代码仓库、部署密钥),任一命中整个不列;查不完(读不了、超出上限)落「先检查」,不猜。
/// 全部经「扫描树 → 候选清单」这个接缝测,盘上事实用探测注入(零 IO);生产用的探测在临时目录上
/// 另测,最后一条拿真 git 仓库走通全链。
final class ArtifactContentCheckTests: XCTestCase {
    private typealias Fixture = GitIndexFixture

    // MARK: 夹具

    private func dir(
        _ name: String,
        under parent: String,
        bytes: Int64 = 0,
        partial: Bool = false,
        children: [SpaceNode] = []
    ) -> SpaceNode {
        SpaceNode(
            name: name,
            path: parent == "/" ? "/" + name : parent + "/" + name,
            kind: .directory,
            accountedBytes: max(bytes, children.reduce(Int64(0)) { $0 + $1.accountedBytes }),
            isPartial: partial,
            children: children
        )
    }

    /// 一个项目下三种产物:node_modules(安全档,package.json 在项目根)、dist 与 build(不设标记,先检查)。
    /// 项目根带一个 .git 目录节点:仓库元数据要在扫描树里,检查才会去读它。
    private func project(
        at path: String = "/dev/proj",
        nodeModulesChildren: [SpaceNode] = [],
        nodeModulesPartial: Bool = false
    ) -> SpaceNode {
        dir((path as NSString).lastPathComponent, under: (path as NSString).deletingLastPathComponent, children: [
            dir(".git", under: path),
            dir("node_modules", under: path, bytes: 100, partial: nodeModulesPartial, children: nodeModulesChildren),
            dir("dist", under: path, bytes: 50),
            dir("build", under: path, bytes: 30),
        ])
    }

    /// 扫描根 /dev,自己就带着仓库元数据(.git 在 /dev 下)。
    private func rootHoldingARepository(_ children: [SpaceNode]) -> SpaceNode {
        dir("dev", under: "/", children: [dir(".git", under: "/dev")] + children)
    }

    private func root(_ children: [SpaceNode]) -> SpaceNode {
        dir("dev", under: "/", children: children)
    }

    private let projectRepository = GitDirectoryLookup.repository(
        workingDirectory: "/dev/proj", gitDirectory: "/dev/proj/.git"
    )

    private func rule(_ id: String) throws -> ProjectArtifactRule {
        try XCTUnwrap(ProjectArtifactRuleTable.builtin.first { $0.id == id })
    }

    private func match(
        _ trees: [SpaceNode],
        roots: [String] = ["/dev"],
        probe: ArtifactContentProbes,
        fileExists: (String) -> Bool = { $0.hasSuffix("/package.json") }
    ) -> [JunkCandidate] {
        ProjectArtifactMatcher.artifacts(
            in: trees, roots: roots, excludedPathPrefixes: [],
            fileExists: fileExists,
            fileExtensions: { _ in [] },
            contentProbe: probe
        )
    }

    private func ids(_ out: [JunkCandidate]) -> [String] {
        out.map(\.ruleID)
    }

    /// 探测的记录本(`@unchecked Sendable` 的前提:唯一可变状态 `storage` 由 `lock` 串行化,
    /// 锁内无 await——探测闭包是 `@Sendable` 的,可能从并发域调进来)。
    private final class CallLog: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String] = []

        func record(_ call: String) {
            lock.lock()
            storage.append(call)
            lock.unlock()
        }

        var calls: [String] {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    /// 探测的假实现:`repositories` = 各目录往上找到的结果(没登记 = 不在仓库里);`files` = 文件内容
    /// (没登记 = 读不了);`children` = 各目录的直接子项(nil = 读不了;没登记 = 空目录)。
    private func makeProbe(
        repositories: [String: GitDirectoryLookup] = [:],
        files: [String: Data] = [:],
        children: [String: [String]?] = [:],
        log: CallLog? = nil
    ) -> ArtifactContentProbes {
        ArtifactContentProbes(
            enclosingRepository: { directory in
                log?.record("repository \(directory)")
                return repositories[directory] ?? .none
            },
            filePrefix: { path, limit in
                log?.record("file \(path) \(limit)")
                return files[path]
            },
            childNames: { path in
                log?.record("children \(path)")
                return children[path] ?? []
            }
        )
    }

    private var allThree: [String] {
        ["artifact.node_modules", "artifact.dist", "artifact.gradle-build"]
    }

    // MARK: 干净的:照规则自己的档位

    func testCleanArtifactOutsideAnyRepositoryKeepsItsTier() throws {
        let out = match([root([project()])], probe: .nothingOnDisk)
        XCTAssertEqual(ids(out), allThree)
        XCTAssertEqual(out.first?.tier, .safe)
        XCTAssertEqual(out.first?.rationale, try rule("artifact.node_modules").displayedRationale)
    }

    // MARK: ① 目录里有被仓库跟踪的文件 → 不列

    func testTrackedFilesKeepTheArtifactOut() {
        let probe = makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["dist/out.js", "src/main.js"])]
        )
        let out = match([root([project()])], probe: probe)
        XCTAssertEqual(ids(out), ["artifact.node_modules", "artifact.gradle-build"], "dist 里有被跟踪的文件,整个不列;别的不受影响")
        XCTAssertEqual(out.first?.tier, .safe)
    }

    func testTrackedMatchIgnoresCase() {
        // 磁盘上的拼写与仓库里记的大小写不同(默认的 APFS 卷不区分大小写):照样算被跟踪。
        let probe = makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["Dist/OUT.js"])]
        )
        XCTAssertEqual(
            ids(match([root([project()])], probe: probe)),
            ["artifact.node_modules", "artifact.gradle-build"]
        )
    }

    /// 产物目录自己被登记成一个条目(子模块那种),或稀疏索引只登记到它上面的一层目录。
    func testWholeDirectoryEntriesAlsoCount() {
        var probe = makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["node_modules"])]
        )
        XCTAssertEqual(ids(match([root([project()])], probe: probe)), ["artifact.dist", "artifact.gradle-build"])

        probe = makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["node_modules/"])]
        )
        XCTAssertEqual(ids(match([root([project()])], probe: probe)), ["artifact.dist", "artifact.gradle-build"])

        let nested = dir("proj", under: "/dev", children: [
            dir(".git", under: "/dev/proj"),
            dir("no", under: "/dev/proj", children: [
                dir("node_modules", under: "/dev/proj/no", bytes: 10),
            ]),
        ])
        probe = makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["no/"])]
        )
        XCTAssertTrue(match([root([nested])], probe: probe).isEmpty, "产物在一层稀疏目录条目之下")
    }

    /// 同一个仓库下的几个产物,索引只读一次;同一个目录只问一次它在不在仓库里。
    func testIndexIsReadOncePerRepository() {
        let log = CallLog()
        _ = match([root([project()])], probe: makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["src/main.js"])],
            log: log
        ))
        XCTAssertEqual(log.calls.filter { $0.hasPrefix("file ") }.count, 1)
        XCTAssertEqual(log.calls.filter { $0.hasPrefix("repository ") }, ["repository /dev/proj"])
    }

    // MARK: ① 查不完 → 落「先检查」,照列

    func testIndexThatCannotBeReadLandsInCheckFirst() throws {
        let base = try rule("artifact.node_modules").displayedRationale
        let cases: [(note: String, index: Data?, suffix: String)] = [
            ("读不到", nil, "(所在仓库的跟踪清单读不了,归「先检查」)"),
            (
                "拆分索引",
                Fixture.index(version: 2, entries: [Fixture.entry("a", version: 2)], extensions: [("link", [])]),
                "(所在仓库的跟踪清单读不了,归「先检查」)"
            ),
            ("不是索引文件", Data("junk".utf8), "(所在仓库的跟踪清单读不了,归「先检查」)"),
            ("超出大小上限", Data(count: ArtifactContentLimits.standard.indexBytes + 1), "(所在仓库的跟踪清单太大,归「先检查」)"),
        ]
        for sample in cases {
            let out = match([root([project()])], probe: makeProbe(
                repositories: ["/dev/proj": projectRepository],
                files: sample.index.map { ["/dev/proj/.git/index": $0] } ?? [:]
            ))
            XCTAssertEqual(ids(out), allThree, sample.note)
            XCTAssertEqual(out.first?.tier, .checkFirst, sample.note)
            XCTAssertEqual(out.first?.rationale, base + sample.suffix, sample.note)
        }
    }

    func testRepositoryThatCannotBeResolvedLandsInCheckFirst() {
        // 产物目录的上一层说不清它在不在仓库里。
        var out = match([root([project()])], probe: makeProbe(repositories: ["/dev/proj": .unreadable]))
        XCTAssertEqual(ids(out), allThree)
        XCTAssertEqual(out.first?.tier, .checkFirst)

        // 上一层说没有仓库,再上一层(恰好是扫描根)说不清:一样不敢担保。
        out = match([root([project()])], probe: makeProbe(repositories: ["/dev": .unreadable]))
        XCTAssertEqual(out.first?.tier, .checkFirst)
    }

    /// 往上找仓库,到扫描根为止;扫描根之上的不问。
    func testRepositoryLookupStopsAtTheScanRoot() {
        let outer = GitDirectoryLookup.repository(workingDirectory: "/dev", gitDirectory: "/dev/.git")
        let log = CallLog()
        let probe = makeProbe(
            repositories: ["/dev": outer],
            files: ["/dev/.git/index": Fixture.tracking(["proj/node_modules/leftpad/index.js"])],
            log: log
        )
        let tree = rootHoldingARepository([project()])
        let out = match([tree], roots: ["/dev/proj"], probe: probe)
        XCTAssertEqual(ids(out), allThree, "扫描根是 /dev/proj:/dev 上的仓库不问")
        XCTAssertEqual(out.first?.tier, .safe)
        XCTAssertEqual(log.calls, [
            "repository /dev/proj", "children /dev/proj/node_modules", "children /dev/proj/dist",
            "children /dev/proj/build",
        ], "只问到扫描根这一层")

        XCTAssertEqual(
            ids(match([tree], roots: ["/dev"], probe: probe)),
            ["artifact.dist", "artifact.gradle-build"],
            "扫描根是 /dev:同一个仓库就管用了"
        )
    }

    /// 链接式 worktree:元数据目录在主仓库的 .git/worktrees 下,不在这个产物的祖先链上——
    /// 扫描树覆盖得到就去读,覆盖不到(被排除、在别的卷、指针断了)就不读、落先检查。
    func testGitDirectoryOutsideTheScanIsNotRead() {
        let log = CallLog()
        let out = match([root([project()])], probe: makeProbe(
            repositories: ["/dev/proj": .repository(workingDirectory: "/dev/proj", gitDirectory: "/elsewhere/.git")],
            files: ["/elsewhere/.git/index": Fixture.tracking(["node_modules/leftpad/index.js"])],
            log: log
        ))
        XCTAssertEqual(ids(out), allThree)
        XCTAssertEqual(out.first?.tier, .checkFirst)
        XCTAssertFalse(log.calls.contains { $0.hasPrefix("file ") }, "扫描范围之外的地方一个字节都不读")
    }

    func testGitDirectoryInsideTheScanIsReadWithTheWorkTreeAsItsRoot() {
        let main = dir("main", under: "/dev", children: [
            dir(".git", under: "/dev/main", children: [
                dir("worktrees", under: "/dev/main/.git", children: [
                    dir("x", under: "/dev/main/.git/worktrees"),
                ]),
            ]),
        ])
        let worktree = dir("wt", under: "/dev", children: [project(at: "/dev/wt/proj")])
        let probe = makeProbe(
            repositories: ["/dev/wt/proj": .repository(
                workingDirectory: "/dev/wt/proj", gitDirectory: "/dev/main/.git/worktrees/x"
            )],
            files: ["/dev/main/.git/worktrees/x/index": Fixture.tracking(["node_modules/leftpad/index.js"])]
        )
        XCTAssertEqual(ids(match([root([main, worktree])], probe: probe)), ["artifact.dist", "artifact.gradle-build"])
    }

    // MARK: ② 含嵌套的代码仓库 → 不列(沿扫描树找 .git 目录,零额外读盘)

    func testNestedRepositoryKeepsTheArtifactOut() {
        // 产物目录自己就是一个仓库。
        var out = match(
            [root([project(nodeModulesChildren: [dir(".git", under: "/dev/proj/node_modules")])])],
            probe: .nothingOnDisk
        )
        XCTAssertEqual(ids(out), ["artifact.dist", "artifact.gradle-build"])

        // 更深处有一个:依赖的检出(SwiftPM 的 .build/checkouts、Composer 的 vendor 都是这个形状)。
        let checkout = dir("vendor", under: "/dev/proj/node_modules", children: [
            dir("leftpad", under: "/dev/proj/node_modules/vendor", children: [
                dir(".git", under: "/dev/proj/node_modules/vendor/leftpad"),
            ]),
        ])
        out = match([root([project(nodeModulesChildren: [checkout])])], probe: .nothingOnDisk)
        XCTAssertEqual(ids(out), ["artifact.dist", "artifact.gradle-build"])
    }

    func testPartiallyScannedArtifactLandsInCheckFirst() {
        let out = match([root([project(nodeModulesPartial: true)])], probe: .nothingOnDisk)
        XCTAssertEqual(ids(out), allThree, "子树没扫全:有没有嵌套仓库不敢担保,照列但落先检查")
        XCTAssertEqual(out.first?.tier, .checkFirst)
        XCTAssertEqual(out.first?.rationale.hasSuffix("(产物目录没扫全,归「先检查」)"), true)
    }

    /// 一边没查完、另一边查出了拒绝:拒绝照样算数——不列,而不是落「先检查」。三种组合各一例。
    func testRefusalBeatsAnUnfinishedCheck() {
        // 子树没扫全 + 顶层放着 .env。
        var out = match(
            [root([project(nodeModulesPartial: true)])],
            probe: makeProbe(children: ["/dev/proj/node_modules": ["lodash", ".env"]])
        )
        XCTAssertEqual(ids(out), ["artifact.dist", "artifact.gradle-build"])

        // 子树没扫全 + 被仓库跟踪。
        out = match([root([project(nodeModulesPartial: true)])], probe: makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["node_modules/leftpad/index.js"])]
        ))
        XCTAssertEqual(ids(out), ["artifact.dist", "artifact.gradle-build"])

        // 顶层读不了 + 里面有嵌套仓库。
        let nested = root([project(nodeModulesChildren: [dir(".git", under: "/dev/proj/node_modules")])])
        out = match([nested], probe: makeProbe(children: ["/dev/proj/node_modules": nil]))
        XCTAssertEqual(ids(out), ["artifact.dist", "artifact.gradle-build"])
    }

    // MARK: ③ 含部署密钥 → 不列(只看产物目录的直接一层)

    func testCredentialNamesInTheTopLevelKeepTheArtifactOut() {
        let suspicious = [
            ".ssh", ".aws", "secrets", "deploy_key.pem", "server.key", "cert.p12", "id_rsa",
            "id_ed25519_work", ".env", ".env.production", ".netrc", ".git-credentials",
        ]
        for name in suspicious {
            let out = match(
                [root([project()])],
                probe: makeProbe(children: ["/dev/proj/node_modules": ["lodash", name]])
            )
            XCTAssertFalse(ids(out).contains("artifact.node_modules"), name)
            XCTAssertEqual(ids(out).count, 2, "\(name):别的产物不受影响")
        }
        let ordinary = [".env.example", ".env.sample", "id_rsa.pub", "README.md", "package.json", "cert.cer", "keys"]
        for name in ordinary {
            let out = match(
                [root([project()])],
                probe: makeProbe(children: ["/dev/proj/node_modules": ["lodash", name]])
            )
            XCTAssertEqual(ids(out), allThree, name)
            XCTAssertEqual(out.first?.tier, .safe, name)
        }
    }

    func testUnreadableOrHugeTopLevelLandsInCheckFirst() {
        var out = match([root([project()])], probe: makeProbe(children: ["/dev/proj/node_modules": nil]))
        XCTAssertEqual(ids(out), allThree, "读不了直接子项:照列")
        XCTAssertEqual(out.first?.tier, .checkFirst)
        XCTAssertEqual(out.first?.rationale.hasSuffix("(产物目录的内容读不了,归「先检查」)"), true)

        let fiftyThousand = (0 ..< ArtifactContentLimits.standard.topLevelEntries).map { "pkg\($0)" }
        out = match([root([project()])], probe: makeProbe(children: ["/dev/proj/node_modules": fiftyThousand]))
        XCTAssertEqual(out.first?.tier, .safe, "恰好到上限还查得完")
        out = match(
            [root([project()])],
            probe: makeProbe(children: ["/dev/proj/node_modules": fiftyThousand + ["one more"]])
        )
        XCTAssertEqual(out.first?.tier, .checkFirst, "超出了就不敢担保")
        XCTAssertEqual(out.first?.rationale.hasSuffix("(产物目录的直接内容太多,没法逐个查,归「先检查」)"), true)
    }

    /// 本来就是「先检查」的产物查不完时,档位不变、说明不加话。
    func testCheckFirstArtifactIsNotRelabelledWhenTheCheckIsUnfinished() throws {
        let out = match([root([project()])], probe: makeProbe(repositories: ["/dev/proj": .unreadable]))
        let build = try XCTUnwrap(out.first { $0.ruleID == "artifact.gradle-build" })
        XCTAssertEqual(build.tier, .checkFirst)
        XCTAssertEqual(build.rationale, try rule("artifact.gradle-build").displayedRationale)
    }

    // MARK: 上限(条目数)——组件层用很小的上限测,免得为了一条用例造上百万个节点

    func testEntryLimitsAreEnforced() {
        let limits = ArtifactContentLimits(
            nestedScanEntries: 20, topLevelEntries: 5, indexBytes: 1 << 10, indexEntries: 3
        )
        let trees = [root([project()])]
        let nodeModules = dir("node_modules", under: "/dev/proj", bytes: 100)

        // 嵌套仓库的查找:产物子树的条目数(目录 + 文件)超过上限 → 不敢担保。
        let twentyOneDirs = (0 ..< 11).map { index in
            dir("d\(index)", under: "/dev/proj/node_modules", children: [
                dir("e\(index)", under: "/dev/proj/node_modules/d\(index)"),
            ])
        }
        var check = ArtifactContentCheck(trees: trees, probe: .nothingOnDisk, limits: limits)
        XCTAssertEqual(
            check.verdict(
                for: dir("node_modules", under: "/dev/proj", children: Array(twentyOneDirs.prefix(10))),
                scanRoot: "/dev"
            ),
            .clear,
            "10 个子目录 + 它们各一个子目录 = 20 条,恰好到上限"
        )
        XCTAssertEqual(
            check.verdict(for: dir("node_modules", under: "/dev/proj", children: twentyOneDirs), scanRoot: "/dev"),
            .unverifiable(.nestedScanTooLarge)
        )

        // 索引的字节数与条目数各自有上限。
        check = ArtifactContentCheck(trees: trees, probe: makeProbe(
            repositories: ["/dev/proj": projectRepository], files: ["/dev/proj/.git/index": Data(count: (1 << 10) + 1)]
        ), limits: limits)
        XCTAssertEqual(check.verdict(for: nodeModules, scanRoot: "/dev"), .unverifiable(.indexTooLarge))
        check = ArtifactContentCheck(trees: trees, probe: makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["a", "b", "c", "d"])]
        ), limits: limits)
        XCTAssertEqual(check.verdict(for: nodeModules, scanRoot: "/dev"), .unverifiable(.indexTooLarge))
        check = ArtifactContentCheck(trees: trees, probe: makeProbe(
            repositories: ["/dev/proj": projectRepository],
            files: ["/dev/proj/.git/index": Fixture.tracking(["a", "b", "c"])]
        ), limits: limits)
        XCTAssertEqual(check.verdict(for: nodeModules, scanRoot: "/dev"), .clear, "恰好到上限还查得完")
    }

    // MARK: 生产用的探测(临时目录;读不了 = nil)

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pulse-content-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testLiveRepositoryLookup() throws {
        let base = try temporaryDirectory()
        let plain = base.appendingPathComponent("plain", isDirectory: true)
        let withGitDirectory = base.appendingPathComponent("cloned", isDirectory: true)
        let worktree = base.appendingPathComponent("worktree", isDirectory: true)
        let broken = base.appendingPathComponent("broken", isDirectory: true)
        for directory in [plain, withGitDirectory, worktree, broken] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        try FileManager.default.createDirectory(
            at: withGitDirectory.appendingPathComponent(".git", isDirectory: true),
            withIntermediateDirectories: false
        )
        try Data("gitdir: ../main/.git/worktrees/x\n".utf8).write(to: worktree.appendingPathComponent(".git"))
        try Data("not a redirect\n".utf8).write(to: broken.appendingPathComponent(".git"))
        let probe = ArtifactContentProbes.live

        XCTAssertEqual(probe.enclosingRepository(plain.path), .none)
        XCTAssertEqual(
            probe.enclosingRepository(withGitDirectory.path),
            .repository(workingDirectory: withGitDirectory.path, gitDirectory: withGitDirectory.path + "/.git")
        )
        // 相对路径按 .git 文件所在的目录算,`..` 只按字面折掉(不去问盘)。
        XCTAssertEqual(
            probe.enclosingRepository(worktree.path),
            .repository(workingDirectory: worktree.path, gitDirectory: base.path + "/main/.git/worktrees/x")
        )
        XCTAssertEqual(probe.enclosingRepository(broken.path), .unreadable)
    }

    /// `.git` 是个文件时只认普通文件,而且先看大小再读:符号链接不跟(指到哪都不知道,可能指到
    /// 扫描范围之外),超长的也不读。
    func testLiveRepositoryLookupDoesNotFollowLinkedOrOversizedPointers() throws {
        let base = try temporaryDirectory()
        let linked = base.appendingPathComponent("linked", isDirectory: true)
        let oversized = base.appendingPathComponent("oversized", isDirectory: true)
        let linkedDirectory = base.appendingPathComponent("linked-directory", isDirectory: true)
        for directory in [linked, oversized, linkedDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        // 一份放在别处的指针,`linked/.git` 是指向它的符号链接——内容本身是合法的指针。
        let elsewhere = base.appendingPathComponent("elsewhere.txt")
        try Data("gitdir: /somewhere/else\n".utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(
            atPath: linked.appendingPathComponent(".git").path,
            withDestinationPath: elsewhere.path
        )
        try Data(repeating: 0x23, count: 5000).write(to: oversized.appendingPathComponent(".git"))
        // `.git` 是指向一个目录的符号链接。
        try FileManager.default.createDirectory(
            at: base.appendingPathComponent("real.git", isDirectory: true),
            withIntermediateDirectories: false
        )
        try FileManager.default.createSymbolicLink(
            atPath: linkedDirectory.appendingPathComponent(".git").path,
            withDestinationPath: base.appendingPathComponent("real.git").path
        )
        let probe = ArtifactContentProbes.live

        XCTAssertEqual(probe.enclosingRepository(linked.path), .unreadable, "符号链接不跟")
        XCTAssertEqual(probe.enclosingRepository(oversized.path), .unreadable, "超长的不读")
        XCTAssertEqual(probe.enclosingRepository(linkedDirectory.path), .unreadable, "指向目录的符号链接也不跟")
    }

    func testLiveFilePrefixStopsJustPastTheLimit() throws {
        let directory = try temporaryDirectory()
        let file = directory.appendingPathComponent("index")
        try Data(repeating: 7, count: 10).write(to: file)
        let probe = ArtifactContentProbes.live

        XCTAssertEqual(probe.filePrefix(file.path, 4), Data(repeating: 7, count: 5), "多读一个字节,调用方凭它发现超出")
        XCTAssertEqual(probe.filePrefix(file.path, 100), Data(repeating: 7, count: 10), "不够上限就给全部")
        XCTAssertNil(probe.filePrefix(directory.appendingPathComponent("missing").path, 4))

        // 上限跨过读取块(64 KiB)时也只交出「上限 + 1」个字节:块比剩余的上限大,不能把读过的头整块交出去。
        try Data(repeating: 9, count: 200_000).write(to: directory.appendingPathComponent("big"))
        let big = directory.appendingPathComponent("big").path
        XCTAssertEqual(probe.filePrefix(big, 100_000)?.count, 100_001)
        XCTAssertEqual(probe.filePrefix(big, 199_999)?.count, 200_000, "不够上限就给全部")

        // 不跟符号链接:指向真文件的链接也不读(要读的是哪一份,由调用方按扫描树定)。
        try FileManager.default.createSymbolicLink(
            atPath: directory.appendingPathComponent("alias").path,
            withDestinationPath: file.path
        )
        XCTAssertNil(probe.filePrefix(directory.appendingPathComponent("alias").path, 4), "符号链接不跟")

        // 管道不读也不卡:打开之后核对不是普通文件,直接给 nil(不会等到有写入方为止)。
        // 万一「不阻塞」被改坏,读取会卡在打开那一步——两秒后有人在另一头开一下写端,让它读出
        // 空数据、断言失败,而不是把整个测试进程挂死。
        let pipePath = directory.appendingPathComponent("pipe").path
        XCTAssertEqual(mkfifo(pipePath, 0o600), 0)
        let lateWriter = Task.detached {
            try? await Task.sleep(for: .seconds(2))
            // 没人读就立刻失败:正常路径下这一下什么也不做,不会自己也卡住。
            let writer = open(pipePath, O_WRONLY | O_NONBLOCK)
            if writer >= 0 {
                close(writer)
            }
        }
        XCTAssertNil(probe.filePrefix(pipePath, 4), "管道")
        lateWriter.cancel()
    }

    func testLiveChildNamesListWhatIsThereWithoutFollowingLinks() throws {
        let directory = try temporaryDirectory()
        try Data().write(to: directory.appendingPathComponent("a"))
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("b", isDirectory: true),
            withIntermediateDirectories: false
        )
        try FileManager.default.createSymbolicLink(
            atPath: directory.appendingPathComponent("link").path,
            withDestinationPath: "/nonexistent"
        )
        let locked = directory.appendingPathComponent("locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
        }
        let probe = ArtifactContentProbes.live

        XCTAssertEqual(try Set(XCTUnwrap(probe.childNames(directory.path))), ["a", "b", "link", "locked"])
        XCTAssertNil(probe.childNames(locked.path), "读不了的目录给 nil,不当作空目录")
        XCTAssertNil(probe.childNames(directory.appendingPathComponent("missing").path))
    }

    // MARK: 拿真 git 仓库走通全链(找不到可直接运行的 git 就跳过)

    func testEndToEndOnARealRepository() throws {
        // SHA-1 与 SHA-256 两种仓库各走一遍:SHA-256 的索引是另一种形状,「被跟踪 → 不列」对它
        // 也要精确生效,而不是落进「读不了 → 先检查」。
        for hashFormat in ["sha1", "sha256"] {
            try assertEndToEndOnARealRepository(hashFormat: hashFormat)
        }
    }

    private func assertEndToEndOnARealRepository(hashFormat: String) throws {
        let git = try GitIndexFileTests.realGitExecutable()
        let base = try temporaryDirectory()
        let repository = base.appendingPathComponent("repo", isDirectory: true)
        for folder in ["repo/dist", "repo/node_modules/leftpad"] {
            try FileManager.default.createDirectory(
                at: base.appendingPathComponent(folder, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        try Data("{}".utf8).write(to: repository.appendingPathComponent("package.json"))
        try Data("x".utf8).write(to: repository.appendingPathComponent("dist/out.js"))
        try Data("x".utf8).write(to: repository.appendingPathComponent("node_modules/leftpad/index.js"))
        try GitIndexFileTests.run(git, ["init", "-q", "--object-format=\(hashFormat)"], in: repository)
        try GitIndexFileTests.run(git, ["add", "package.json", "dist"], in: repository)

        // 扫描根是临时目录本身(树上得有这个节点),仓库是它下面的 repo。
        func tree(nodeModulesChildren: [SpaceNode]) -> SpaceNode {
            node((base.path as NSString).lastPathComponent, path: base.path, children: [
                node("repo", path: repository.path, children: [
                    node(".git", path: repository.path + "/.git"),
                    node("dist", path: repository.path + "/dist", bytes: 50),
                    node(
                        "node_modules",
                        path: repository.path + "/node_modules",
                        bytes: 100,
                        children: nodeModulesChildren
                    ),
                ]),
            ])
        }
        func artifacts(in tree: SpaceNode) -> [JunkCandidate] {
            ProjectArtifactMatcher.artifacts(
                in: [tree], roots: [base.path], excludedPathPrefixes: [],
                fileExists: { FileManager.default.fileExists(atPath: $0) },
                fileExtensions: { ProjectArtifactMatcher.fileExtensions(ofDirectory: $0) },
                contentProbe: .live
            )
        }

        let clean = artifacts(in: tree(nodeModulesChildren: [
            node("leftpad", path: repository.path + "/node_modules/leftpad"),
        ]))
        XCTAssertEqual(ids(clean), ["artifact.node_modules"], "被跟踪的 dist 不列;干净且不在仓库跟踪里的 node_modules 照列")
        XCTAssertEqual(clean.first?.tier, .safe)

        // 产物里出现一个嵌套的仓库:整个不列。
        try GitIndexFileTests.run(git, ["init", "-q"], in: repository.appendingPathComponent("node_modules/leftpad"))
        let nested = repository.appendingPathComponent("node_modules/leftpad/.git").path
        XCTAssertTrue(FileManager.default.fileExists(atPath: nested))
        XCTAssertTrue(artifacts(in: tree(nodeModulesChildren: [
            node("leftpad", path: repository.path + "/node_modules/leftpad", children: [
                node(".git", path: nested),
            ]),
        ])).isEmpty)
    }

    /// 目录节点:按给定路径造(真目录那几条用例的路径来自临时目录)。
    private func node(_ name: String, path: String, bytes: Int64 = 0, children: [SpaceNode] = []) -> SpaceNode {
        SpaceNode(
            name: name, path: path, kind: .directory,
            accountedBytes: max(bytes, children.reduce(Int64(0)) { $0 + $1.accountedBytes }),
            children: children
        )
    }
}
