import Darwin
import Foundation

// MARK: - 项目产物的内容检查(p7-cleaner/11):三类拒绝 + 条目数上限

//
// 名字对上了不等于内容该删。规则的项目标记与拒绝条件都只看产物**旁边**或顶层的一两个名字,
// 这里往里看一层,三类任一命中 = 整个不列(与规则的「拒绝条件」同口径):
//   ① 目录里有被代码仓库跟踪的文件:读所属仓库的索引文件(`GitIndexFile`),不碰产物里的每个文件。
//      所属仓库 = 从产物所在目录往上、到**扫描根为止**第一个带 .git 的目录(目录,或链接式
//      worktree / 子模块那种一行指针的文件)。扫描根之上的不问;指针指向的元数据目录必须落在
//      扫描树里才去读——被排除、在别的卷、指针断了的,一个字节都不读(不去扫到用户没让扫的地方)。
//   ② 含嵌套代码仓库:沿扫描树在产物子树里找 `.git` **目录**,零额外读盘。`.git` 是文件的
//      (子模块、链接式 worktree)在树里看不见:仓库里的那种由 ① 兜住(外层索引把它登记成一个
//      条目),不在任何仓库里的产物深处有这种文件的查不到,是有意留下的口子。
//   ③ 含部署密钥:只看产物目录的**直接一层**。全子树查会误伤——几乎每个 Python 虚拟环境里都有
//      certifi 的根证书包(*.pem,不是私钥),不少 node_modules 带测试用的假私钥;人放进输出目录
//      准备部署用的密钥在顶层。清单是 Pulse 自定的(`ArtifactCredentialNames`),对齐对象没有这项检查。
// 查不完——读不了、超出上限(`ArtifactContentLimits`)、产物子树没扫全——= 不敢担保:落「先检查」,
// 不猜;已经是「先检查」的原样不动。命中拒绝的优先于没查完。
// 判定是纯值:盘上事实一律经 `ArtifactContentProbes` 注入;生产实现见文件末尾,本文件的全部 IO 都在那里。

/// 内容检查的结论。
enum ArtifactContentVerdict: Sendable, Equatable {
    /// 查完了,干净:按规则自己的档位。
    case clear
    /// 命中拒绝条件:不列。
    case refused(ArtifactRefusal)
    /// 没查完,不敢担保:落「先检查」。
    case unverifiable(ArtifactContentGap)
}

enum ArtifactRefusal: Sendable, Equatable {
    /// 目录里有被代码仓库跟踪的文件(含目录自己被登记成条目的子模块)。
    case trackedByGit
    /// 目录里套着另一个代码仓库。
    case nestedRepository
    /// 目录的直接一层里放着私钥、证书库或带令牌的配置。
    case holdsCredentials
}

/// 没查完的原因;`note` 是接在规则说明后面给用户看的那半句。
enum ArtifactContentGap: Sendable, Equatable {
    /// 产物子树有目录没扫到(权限、超深):有没有嵌套仓库不敢担保。
    case partialScan
    case nestedScanTooLarge
    /// 往上找仓库时,有一层的 .git 在、但读不出它指向哪里。
    case repositoryUnreadable
    /// 仓库元数据目录不在扫描树里。
    case repositoryOutsideScan
    case indexUnreadable
    case indexTooLarge
    case topLevelUnreadable
    case topLevelTooLarge

    var note: String {
        switch self {
        case .partialScan: "产物目录没扫全,归「先检查」"
        case .nestedScanTooLarge: "产物目录里的东西太多,没法逐个查里面有没有别的代码仓库,归「先检查」"
        case .repositoryUnreadable: "所在仓库的元数据读不了,归「先检查」"
        case .repositoryOutsideScan: "所在仓库的元数据不在这次扫描的范围里,归「先检查」"
        case .indexUnreadable: "所在仓库的跟踪清单读不了,归「先检查」"
        case .indexTooLarge: "所在仓库的跟踪清单太大,归「先检查」"
        case .topLevelUnreadable: "产物目录的内容读不了,归「先检查」"
        case .topLevelTooLarge: "产物目录的直接内容太多,没法逐个查,归「先检查」"
        }
    }
}

/// 内容检查的各项上限:超过就不查了,按「不敢担保」处理。数值怎么定的写在每一项上。
struct ArtifactContentLimits: Sendable, Equatable {
    /// 嵌套仓库:产物子树的条目数(目录 + 文件 + 符号链接)。只是内存里走扫描树、不读盘,
    /// 最大的 node_modules 也就几十万条——一百万留了一倍余量,纯粹是护栏。
    var nestedScanEntries: Int
    /// 部署密钥:产物目录直接一层的条目数。大型前端项目扁平安装的 node_modules,顶层目录可以到
    /// 几千;五万是它的十倍,再多的目录不是正常的产物目录(列目录本身是一次系统调用,挡的只是
    /// 后面的逐个比对)。
    var topLevelEntries: Int
    /// 仓库索引:文件字节数与条目数。**读索引发生在主线程上**(候选随扫描结果算一次),所以上限
    /// 按「一次读盘 + 校验 + 解析不过几十毫秒」定:十万条大约 12 MB。十万上下的仓库(多数应用
    /// 工程)还查得完;再大的(浏览器、操作系统那种量级)落「先检查」。
    var indexBytes: Int
    var indexEntries: Int

    static let standard = ArtifactContentLimits(
        nestedScanEntries: 1_000_000,
        topLevelEntries: 50000,
        indexBytes: 12 << 20,
        indexEntries: 100_000
    )
}

/// 某个目录带不带仓库元数据(「从它往上找」的一步;往上走多远由 `ArtifactContentCheck` 管)。
public enum GitDirectoryLookup: Sendable, Equatable {
    /// 这个目录不是仓库的工作目录。
    case none
    /// 是:工作目录与读元数据的目录。两者可以不挨着——链接式 worktree 的 .git 是个文件,
    /// 指向主仓库 .git/worktrees 下的目录。
    case repository(workingDirectory: String, gitDirectory: String)
    /// 有 .git,但读不出它指向哪里。
    case unreadable
}

/// 内容检查要的盘上事实:全部只读;返回 nil = 读不了(不是「没有」)。
public struct ArtifactContentProbes: Sendable {
    /// 某个目录带不带仓库元数据。
    public var enclosingRepository: @Sendable (String) -> GitDirectoryLookup
    /// 一个文件的前 `limit + 1` 个字节(多读的一个用来发现超出上限);读不了 = nil。
    public var filePrefix: @Sendable (String, Int) -> Data?
    /// 一个目录的直接子项的名字(文件、目录、符号链接都算,不跟着链接走);读不了 = nil。
    public var childNames: @Sendable (String) -> [String]?

    public init(
        enclosingRepository: @escaping @Sendable (String) -> GitDirectoryLookup,
        filePrefix: @escaping @Sendable (String, Int) -> Data?,
        childNames: @escaping @Sendable (String) -> [String]?
    ) {
        self.enclosingRepository = enclosingRepository
        self.filePrefix = filePrefix
        self.childNames = childNames
    }

    /// 一律读不了:匹配器的默认值——漏传 = 所有产物落「先检查」,不会悄悄放行。
    public static let unavailable = ArtifactContentProbes(
        enclosingRepository: { _ in .unreadable },
        filePrefix: { _, _ in nil },
        childNames: { _ in nil }
    )

    /// 生产实现。
    public static let live = ArtifactContentProbes(
        enclosingRepository: { GitDirectoryLocator.lookup(in: $0) },
        filePrefix: { BoundedFileReader.read($0, limit: $1) },
        childNames: { try? FileManager.default.contentsOfDirectory(atPath: $0) }
    )
}

/// 一次匹配里的内容检查:仓库定位的结果与索引的读数按目录记住,同一个仓库只读一次。
struct ArtifactContentCheck {
    private let trees: [SpaceNode]
    private let probe: ArtifactContentProbes
    private let limits: ArtifactContentLimits
    private var repositories: [String: GitDirectoryLookup] = [:]
    /// 仓库元数据目录 → 索引读数。读不了也记住,不重复去读。
    private var indexes: [String: IndexReading] = [:]

    init(trees: [SpaceNode], probe: ArtifactContentProbes, limits: ArtifactContentLimits = .standard) {
        self.trees = trees
        self.probe = probe
        self.limits = limits
    }

    /// - Parameters:
    ///   - artifact: 扫描树里的产物节点。
    ///   - scanRoot: 这次匹配的扫描根(树上那个节点的路径):往上找仓库到它为止。
    mutating func verdict(for artifact: SpaceNode, scanRoot: String) -> ArtifactContentVerdict {
        var gap: ArtifactContentGap?

        // ② 先做:不碰盘,命中就不用再读任何东西。子树没扫全也先找——找得到的照样算。
        switch nestedRepository(in: artifact) {
        case .refused: return .refused(.nestedRepository)
        case let .unfinished(reason): gap = reason
        case .clear:
            if artifact.isPartial {
                gap = .partialScan
            }
        }

        // ①
        switch trackedFiles(in: artifact, scanRoot: scanRoot) {
        case .refused: return .refused(.trackedByGit)
        case let .unfinished(reason): gap = gap ?? reason
        case .clear: break
        }

        // ③
        if let names = probe.childNames(artifact.path) {
            if names.count > limits.topLevelEntries {
                gap = gap ?? .topLevelTooLarge
            } else if names.contains(where: ArtifactCredentialNames.isCredential) {
                return .refused(.holdsCredentials)
            }
        } else {
            gap = gap ?? .topLevelUnreadable
        }

        return gap.map { .unverifiable($0) } ?? .clear
    }

    private enum Step {
        case clear
        case refused
        case unfinished(ArtifactContentGap)
    }

    private enum IndexReading {
        case read(TrackedPaths)
        case outsideScan
        case tooLarge
        case unreadable
    }

    /// 沿扫描树在产物子树里找 `.git` 目录。
    private func nestedRepository(in artifact: SpaceNode) -> Step {
        var visited = 0
        var stack = [artifact]
        while let node = stack.popLast() {
            visited += node.children.count + node.fileCount + node.symlinkCount
            if visited > limits.nestedScanEntries {
                return .unfinished(.nestedScanTooLarge)
            }
            for child in node.children where child.kind == .directory {
                if child.name == ".git" {
                    return .refused
                }
                stack.append(child)
            }
        }
        return .clear
    }

    /// 从产物所在目录往上找仓库(到扫描根为止),问它的索引:产物下面有没有被跟踪的东西。
    private mutating func trackedFiles(in artifact: SpaceNode, scanRoot: String) -> Step {
        var directory = (artifact.path as NSString).deletingLastPathComponent
        while true {
            switch repository(at: directory) {
            case let .repository(workingDirectory, gitDirectory):
                guard artifact.path.hasPrefix(workingDirectory + "/") else { return .unfinished(.repositoryUnreadable) }
                let relative = FoldedPath(artifact.path.dropFirst(workingDirectory.count + 1))
                switch trackedPaths(of: gitDirectory) {
                case let .read(tracked): return tracked.covers(relative) ? .refused : .clear
                case .outsideScan: return .unfinished(.repositoryOutsideScan)
                case .tooLarge: return .unfinished(.indexTooLarge)
                case .unreadable: return .unfinished(.indexUnreadable)
                }
            case .unreadable:
                return .unfinished(.repositoryUnreadable)
            case .none:
                guard directory != scanRoot else { return .clear }
                let upper = (directory as NSString).deletingLastPathComponent
                guard upper != directory else { return .clear }
                directory = upper
            }
        }
    }

    private mutating func repository(at directory: String) -> GitDirectoryLookup {
        if let cached = repositories[directory] {
            return cached
        }
        let found = probe.enclosingRepository(directory)
        repositories[directory] = found
        return found
    }

    private mutating func trackedPaths(of gitDirectory: String) -> IndexReading {
        if let cached = indexes[gitDirectory] {
            return cached
        }
        let reading = readIndex(of: gitDirectory)
        indexes[gitDirectory] = reading
        return reading
    }

    /// 元数据目录不在扫描树里的不读;字节数、条目数各自有上限。
    private func readIndex(of gitDirectory: String) -> IndexReading {
        guard SpaceNode.locate(path: gitDirectory, in: trees) != nil else { return .outsideScan }
        guard let data = probe.filePrefix(gitDirectory + "/index", limits.indexBytes) else { return .unreadable }
        guard data.count <= limits.indexBytes else { return .tooLarge }
        switch GitIndexFile.trackedPaths(in: data) {
        case let .tracked(paths) where paths.count <= limits.indexEntries: return .read(TrackedPaths(paths))
        case .tracked: return .tooLarge
        case .unreadable: return .unreadable
        }
    }
}

/// 一个仓库索引里登记的全部路径,折叠成好比较的形状:路径按字节序排好,二分找前缀。
private struct TrackedPaths {
    private let exact: Set<FoldedPath>
    private let sorted: [FoldedPath]

    init(_ paths: [String]) {
        // 稀疏索引的目录条目带尾斜杠:去掉,当作「它下面的东西都可能被跟踪」。
        let folded = paths.map { FoldedPath($0.hasSuffix("/") ? $0.dropLast() : $0[...]) }
        exact = Set(folded)
        sorted = folded.sorted()
    }

    /// 仓库登记的条目里,有没有落在这个路径之下的(或就是它自己、或它上面的一层目录)。
    func covers(_ path: FoldedPath) -> Bool {
        if exact.contains(path) {
            return true
        }
        // 它下面:排序后紧挨着 `path/` 的那一条若以 `path/` 开头,就是它下面的(二分找)。
        let prefix = path.appending("/")
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle].rawValue < prefix.rawValue {
                low = middle + 1
            } else {
                high = middle
            }
        }
        if low < sorted.count, sorted[low].rawValue.hasPrefix(prefix.rawValue) {
            return true
        }
        // 它上面:稀疏索引可能只登记到更上一层目录。
        var ancestor = path.rawValue
        while let slash = ancestor.lastIndex(of: "/") {
            ancestor = String(ancestor[..<slash])
            if exact.contains(FoldedPath(ancestor[...])) {
                return true
            }
        }
        return false
    }
}

/// 路径的折叠形:Unicode 规范化 + 不分大小写。默认的 APFS 卷不区分大小写,磁盘上的拼写可以与
/// 仓库当初记的不同;两边同样折叠才对得上。折得比文件系统更狠只会多拒,不会放过。
struct FoldedPath: Hashable, Comparable {
    let rawValue: String

    init(_ path: Substring) {
        rawValue = path.precomposedStringWithCanonicalMapping.lowercased()
    }

    func appending(_ suffix: String) -> FoldedPath {
        FoldedPath((rawValue + suffix)[...])
    }

    static func < (lhs: FoldedPath, rhs: FoldedPath) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// 一眼像私钥、证书库或带令牌的配置的名字。只拿来看产物目录的直接一层。
enum ArtifactCredentialNames {
    /// 按名全等的目录(或同名文件)。
    static let directoryNames: Set<String> = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", "secrets", ".secrets", "credentials",
    ]
    /// 按扩展名:私钥、证书库、签名密钥库。公钥与证书(cert.cer / .crt / .pub)不算。
    static let fileExtensions: Set<String> = ["pem", "key", "p12", "pfx", "jks", "keystore", "ppk"]
    static let fileNames: Set<String> = [".netrc", "_netrc", ".npmrc", ".git-credentials", ".htpasswd"]
    /// 按前缀的私钥本体:ssh 的默认名字与部署密钥的常见叫法(`.pub` 结尾的是公钥,不算)。
    static let privateKeyStems: [String] = ["id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", "deploy_key", "deploy-key"]
    /// `.env` 里常放着令牌;模板类的是样例,不算。
    static let envTemplates: Set<String> = [".env.example", ".env.sample", ".env.template", ".env.dist"]

    static func isCredential(_ name: String) -> Bool {
        if directoryNames.contains(name) || fileNames.contains(name) {
            return true
        }
        if fileExtensions.contains((name as NSString).pathExtension.lowercased()) {
            return true
        }
        if name.hasPrefix(".env") {
            return !envTemplates.contains(name)
        }
        if name.hasSuffix(".pub") {
            return false
        }
        return privateKeyStems.contains { name.hasPrefix($0) }
    }
}

// MARK: - 生产实现(本文件全部的 IO;只读)

enum GitDirectoryLocator {
    /// `.git` 指针文件最长认多少字节:真 git 写的指针只有一行、几十字节;超长的不是它写的,不读。
    static let maximumRedirectBytes = 4096

    static func lookup(in directory: String) -> GitDirectoryLookup {
        let dotGit = directory + "/.git"
        // `attributesOfItem` 不跟符号链接——链接就是链接,不当成它指向的东西。指到哪不知道,
        // 可能指到扫描范围之外;跟过去读,等于读了用户没让扫的地方。
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: dotGit) else { return .none }
        switch attributes[.type] as? FileAttributeType {
        case .typeDirectory:
            return .repository(workingDirectory: directory, gitDirectory: dotGit)
        case .typeRegular:
            break
        default:
            return .unreadable // 符号链接、管道、套接字……都不碰
        }
        // 链接式 worktree / 子模块:.git 是个文件,一行「gitdir: <路径>」。上面那次看只是粗筛;
        // 真正读的时候由 `BoundedFileReader` 对着已经打开的那份再核一遍,中间被换了也不怕。
        guard
            let data = BoundedFileReader.read(dotGit, limit: maximumRedirectBytes),
            data.count <= maximumRedirectBytes,
            let text = String(bytes: data, encoding: .utf8),
            text.split(whereSeparator: \.isNewline).count == 1,
            let target = GitWorktreeRedirect.gitdir(data),
            let resolved = lexicalAbsolutePath(target.hasPrefix("/") ? target : directory + "/" + target)
        else { return .unreadable }
        return .repository(workingDirectory: directory, gitDirectory: resolved)
    }

    /// 纯字面地折掉 `.` 与 `..`、合并多余的斜杠:不去问盘(指针指到哪是哪,不解析链接)。
    private static func lexicalAbsolutePath(_ path: String) -> String? {
        var parts: [String] = []
        for component in path.split(separator: "/") {
            switch component {
            case ".": continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default: parts.append(String(component))
            }
        }
        return "/" + parts.joined(separator: "/")
    }
}

/// 有界读:一个文件的前 `limit + 1` 个字节(多读的一个让调用方发现超出)。打开时**不跟最后一段的
/// 符号链接、不阻塞**,打开后对着**已经打开的那份**核对是普通文件——先查类型再打开,中间可以被
/// 换成链接、管道或大文件;管道会让「打开来读」卡到有写入方为止。读不了、不是普通文件 = nil。
/// `O_NOFOLLOW` 只管路径的**最后一段**:中间某一段是不是符号链接它不管。这够用的前提在扫描
/// 引擎——目录链接不下潜,能走到这里的路径都是真目录一级级走过来的(`SpaceScanEngine`)。
enum BoundedFileReader {
    /// 一次系统调用读一块:要读的上限最多十几 MB,64 KiB 的块循环次数不多、也不白占内存。
    private static let chunkBytes = 64 << 10

    static func read(_ path: String, limit: Int) -> Data? {
        guard limit >= 0 else { return nil }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: min(chunkBytes, limit + 1))
        while data.count <= limit {
            let received = buffer.withUnsafeMutableBytes { raw in Darwin.read(descriptor, raw.baseAddress, raw.count) }
            if received < 0 {
                if errno == EINTR {
                    continue
                }
                return nil
            }
            if received == 0 {
                break
            } // 读到了头
            data.append(contentsOf: buffer[..<received])
        }
        // 最后一块可能读过了头(块比剩余的上限大):交出去的恰好是 `limit + 1` 个字节以内。
        return data.prefix(limit + 1)
    }
}
