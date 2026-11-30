@testable import PulseCore
import XCTest

/// 读 git 索引文件(`.git/index`)的纯函数(p7-cleaner/11):项目产物里有没有被仓库跟踪的文件,
/// 靠它回答——不起 git 子进程。手写的索引字节在 `GitIndexFixture`,期望值来自格式本身;
/// 另有一条拿真 git 生成的索引对照,免得读与写同错(版本 4 的形状就是它纠正的)。
final class GitIndexFileTests: XCTestCase {
    private typealias ReadResult = GitIndexFile.ReadResult
    private typealias Fixture = GitIndexFixture

    private func trackedPaths(
        in data: Data,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [String] {
        guard case let .tracked(paths) = GitIndexFile.trackedPaths(in: data) else {
            XCTFail("应当读得出", file: file, line: line)
            return []
        }
        return paths
    }

    private func assertUnreadable(
        _ data: Data,
        _ note: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .unreadable(reason) = GitIndexFile.trackedPaths(in: data) else {
            XCTFail("应当报读不了 \(note)", file: file, line: line)
            return
        }
        XCTAssertFalse(reason.isEmpty, "原因要给人看 \(note)", file: file, line: line)
    }

    // MARK: 读得出

    func testReadsVersion2EntriesInOrder() {
        let data = Fixture.index(version: 2, entries: [
            Fixture.entry("a.txt", version: 2),
            Fixture.entry("src/b.txt", version: 2),
            Fixture.entry("中文/名字 with spaces.txt", version: 2),
        ])
        XCTAssertEqual(
            GitIndexFile.trackedPaths(in: data),
            .tracked(["a.txt", "src/b.txt", "中文/名字 with spaces.txt"])
        )
    }

    /// v3 只多一个「扩展标志」字段(意图添加 / 跳过工作区),路径照旧。
    func testReadsVersion3ExtendedEntries() {
        let data = Fixture.index(version: 3, entries: [
            Fixture.entry("kept.txt", version: 3),
            Fixture.entry("skip-worktree.txt", version: 3, extendedFlags: 0x4000),
        ])
        XCTAssertEqual(
            GitIndexFile.trackedPaths(in: data),
            .tracked(["kept.txt", "skip-worktree.txt"])
        )
    }

    /// v4 的路径是相对上一条压缩的:去掉上一条末尾几个字节得到公共前缀,再接上这一条多出来的那节。
    func testDecompressesVersion4Paths() throws {
        let longPrevious = String(repeating: "p", count: 200) + "/x.txt" // 与下一条没有公共前缀,要去掉 200 多字节:变长整数占两个字节
        let data = Fixture.index(version: 4, entries: [
            Fixture.entry("a.txt", version: 4),
            Fixture.entry("src/b.txt", version: 4, previousPath: "a.txt"),
            Fixture.entry("src/c/d.txt", version: 4, previousPath: "src/b.txt"),
            Fixture.entry("other.txt", version: 4, previousPath: "src/c/d.txt"),
            Fixture.entry("其它/名字.txt", version: 4, previousPath: "other.txt"),
            // 整条路径就是上一条的前缀时,公共部分正好等于上一条的全长。
            Fixture.entry("其它/名字.txt", version: 4, previousPath: "其它/名字.txt"),
            Fixture.entry(longPrevious, version: 4, previousPath: "其它/名字.txt"),
            Fixture.entry("z.txt", version: 4, previousPath: longPrevious),
        ])
        XCTAssertEqual(
            try trackedPaths(in: data),
            ["a.txt", "src/b.txt", "src/c/d.txt", "other.txt", "其它/名字.txt", "其它/名字.txt", longPrevious, "z.txt"]
        )
    }

    func testEmptyIndexHasNoPaths() {
        XCTAssertEqual(GitIndexFile.trackedPaths(in: Fixture.index(version: 2, entries: [])), .tracked([]))
    }

    /// 条目后面的扩展块(TREE / UNTR / FSMN 等)按登记的大小跳过,不影响条目。
    func testSkipsExtensionBlocks() throws {
        let data = Fixture.index(
            version: 2,
            entries: [Fixture.entry("a.txt", version: 2), Fixture.entry("b.txt", version: 2)],
            extensions: [("TREE", [1, 2, 3, 4, 5, 6, 7]), ("EOIE", [])]
        )
        XCTAssertEqual(try trackedPaths(in: data), ["a.txt", "b.txt"])
    }

    /// 稀疏索引里的目录条目带尾斜杠,原样交出去,由调用方按前缀比。
    func testKeepsSparseDirectoryEntriesAsTheyAre() throws {
        let data = Fixture.index(
            version: 2,
            entries: [Fixture.entry("src/", version: 2), Fixture.entry("main.c", version: 2)]
        )
        XCTAssertEqual(try trackedPaths(in: data), ["src/", "main.c"])
    }

    /// 路径名超过 4095 字节时 flags 里的长度位写死 0xFFF,只能靠 NUL 找结尾。
    func testFindsTheEndOfAVeryLongPathByItsNul() throws {
        let longName = String(repeating: "长", count: 1500) + ".txt" // 4502 字节
        let data = Fixture.index(
            version: 2,
            entries: [Fixture.entry("a.txt", version: 2), Fixture.entry(longName, version: 2)]
        )
        XCTAssertEqual(try trackedPaths(in: data), ["a.txt", longName])
    }

    // MARK: 读不了就说读不了(调用方落「先检查」,不猜)

    func testRefusesSplitIndex() {
        let data = Fixture.index(
            version: 2, entries: [Fixture.entry("a.txt", version: 2)],
            extensions: [("link", Fixture.be32(0) + Fixture.be32(0))]
        )
        assertUnreadable(data, "拆分索引:条目分散在别的文件里")
    }

    func testRefusesMalformedIndexes() {
        assertUnreadable(Data("nope".utf8) + [0, 0, 0, 2, 0, 0, 0, 0], "签名不对")
        assertUnreadable(Fixture.index(version: 5, entries: []), "不认识的版本")
        assertUnreadable(Data(), "空文件")
        assertUnreadable(Data("DIRC".utf8), "只有半个头")
        let good = Fixture.index(
            version: 2,
            entries: [Fixture.entry("a.txt", version: 2), Fixture.entry("b.txt", version: 2)]
        )
        assertUnreadable(good.prefix(good.count - 30), "最后一条被截断")
        assertUnreadable(good.prefix(good.count - 9), "尾部校验和没写完")
        // 头上说两条,实际只写了一条。
        var lying = Fixture.index(version: 2, entries: [Fixture.entry("a.txt", version: 2)])
        lying.replaceSubrange(8 ..< 12, with: Fixture.be32(2))
        assertUnreadable(lying)
        assertUnreadable(Fixture.index(version: 4, entries: [Fixture.entry("a.txt", version: 2)]), "v4 的头配了 v2 的条目")
    }

    /// 路径名不是合法 UTF-8:整份报读不了。不拿替换字符去比——那会把「被跟踪」比成「没跟踪」。
    func testRefusesPathsThatAreNotUTF8() {
        var entry = Fixture.entry("abc", version: 2) // 3 字节路径,补齐后整条 72 字节
        XCTAssertEqual(entry.count, 72)
        entry[62] = 0xFF
        entry[63] = 0xFE
        entry[64] = 0xFD
        assertUnreadable(Fixture.index(version: 2, entries: [entry]), "路径名是三个非法字节")
    }

    // MARK: 拿真 git 生成的索引对照(读与写不同源)

    /// 真 git 的可执行文件:直接找 Xcode / 命令行工具里的那一份,**不碰 `/usr/bin/git`**——
    /// 那是个垫片,没装命令行工具时它会弹安装框。找不到就跳过。
    static func realGitExecutable() throws -> String {
        for candidate in [
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
            "/Library/Developer/CommandLineTools/usr/bin/git",
        ] where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        throw XCTSkip("本机没有可直接运行的 git")
    }

    /// 在临时目录里起一次 git:只做本地操作,环境隔离(不读用户的 git 配置)。
    static func run(
        _ git: String,
        _ arguments: [String],
        in directory: URL,
        stdout: Pipe? = nil
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["-C", directory.path] + arguments
        process.standardOutput = stdout ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = directory.path
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_AUTHOR_NAME"] = "t"
        environment["GIT_AUTHOR_EMAIL"] = "t@example.invalid"
        environment["GIT_COMMITTER_NAME"] = "t"
        environment["GIT_COMMITTER_EMAIL"] = "t@example.invalid"
        process.environment = environment
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw XCTSkip("git \(arguments.first ?? "") 没跑成功(退出码 \(process.terminationStatus))")
        }
    }

    func testReadsWhatRealGitWrites() throws {
        let git = try Self.realGitExecutable()
        for version in [2, 4] {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("pulse-index-\(version)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
            for folder in ["src/深/nested", "dist", "src/shared"] {
                try FileManager.default.createDirectory(
                    at: directory.appendingPathComponent(folder, isDirectory: true),
                    withIntermediateDirectories: true
                )
            }
            for file in ["a.txt", "src/b.txt", "src/c.txt", "src/深/nested/c.txt", "package.json", "dist/out.js"] {
                try Data("x".utf8).write(to: directory.appendingPathComponent(file))
            }
            try Self.run(git, ["init", "-q"], in: directory)
            try Self.run(git, ["add", "-A"], in: directory)
            if version == 4 {
                try Self.run(git, ["update-index", "--index-version", "4"], in: directory)
            }

            let data = try Data(contentsOf: directory.appendingPathComponent(".git/index"))
            XCTAssertEqual(data.prefix(4), Data("DIRC".utf8))
            let headerVersion = data.withUnsafeBytes {
                UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))
            }
            XCTAssertEqual(headerVersion, UInt32(version), "索引文件的版本头")

            let pipe = Pipe()
            try Self.run(git, ["ls-files", "-z"], in: directory, stdout: pipe)
            let listed = pipe.fileHandleForReading.readDataToEndOfFile()
            let expected = String(bytes: listed, encoding: .utf8)?
                .split(separator: "\0").map(String.init) ?? []
            XCTAssertEqual(expected, [
                "a.txt", "dist/out.js", "package.json", "src/b.txt", "src/c.txt", "src/深/nested/c.txt",
            ])
            XCTAssertEqual(GitIndexFile.trackedPaths(in: data), .tracked(expected), "索引版本 \(version)")
        }
    }
}
