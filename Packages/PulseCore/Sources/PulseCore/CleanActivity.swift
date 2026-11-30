import Foundation

// MARK: - 在用保护(p4-cleaner/05):活动推导 + 判定(纯值,零 IO)

//
// 三路判定(spec 在用保护):①进程 cwd / argv 命中 ②构建进程特征 ③git 活动。
// 输入 = 采样快照的三元组投影(可执行路径 / cwd / argv)——心跳本就每轮在采,
// 这里只是换视角看同一份数据,零新采集。口径两条钉死:
//   · **活动落在候选之内**才保护:终端 cd 在项目外(哪怕家目录)不保护任何项目;
//   · 判定永不缓存:每次调用重新推导,删除前重查(spec 用户故事 11)。

/// 一个进程的活动三元组投影(在用判定的全部输入)。
public struct CleanActivitySample: Sendable, Equatable {
    public var executablePath: String?
    public var cwd: String?
    public var argv: [String]

    public init(executablePath: String?, cwd: String?, argv: [String]) {
        self.executablePath = executablePath
        self.cwd = cwd
        self.argv = argv
    }
}

/// 三元组 → 活动条目(带原因)。Live 活动源只是它的搬运工。
public enum CleanActivityDerivation {
    /// 终端壳(可执行名):cwd 在哪,哪就有「终端驻留」。
    static let shellExecutables: Set<String> = ["zsh", "bash", "fish", "nu", "sh", "csh", "tcsh"]
    /// 构建工具(可执行名):编译器 / 包管理器 / 任务运行器(purge-app 同族口径)。
    static let buildExecutables: Set<String> = [
        "swiftc", "swift-frontend", "swift-build", "swift-run", "swift-package", "swift-test",
        "xcodebuild", "xctest", "cargo", "rustc", "npm", "pnpm", "yarn", "bun", "node",
        "pod", "cocoapods", "gradle", "mvn", "make", "cmake", "ninja", "go", "dotnet",
        "esbuild", "tsc", "webpack", "vite", "turbo",
    ]
    static let gitExecutables: Set<String> = ["git", "gh"]
    /// AI 服务进程(可执行名,p6-cleaner/02 第四路):在场即 AI 组整组在用。
    /// p_comm 不在三元组里,可执行路径基名是等价信号(proc_pidpath);受限时
    /// argv[0] 基名兜底。子命令不区分(serve / run / pull 都在动模型库,都该保护)。
    public static let aiServiceExecutables: Set<String> = ["ollama"]

    /// - Parameters:
    ///   - home: 用户家目录。AI 服务标记(第四路)需要它做锚——服务进程的
    ///     cwd/argv 里通常没有任何用户路径(launchd 直起,cwd = /),路径前缀
    ///     匹配表达不了「AI 组在用」;标记挂在 home 上,消费按组判定
    ///     (见 `CleanInUse.reasons(for:entries:)`)。对前缀判定它是惰性条目:
    ///     祖先方向本就不匹配,不会误伤其他组。nil = 不判第四路(卸载器等
    ///     既有调用方行为不变)。
    /// - Returns: 去重合并后的活动条目(同路径多进程的原因取并集)。
    /// 只发两类:①已分类进程(终端 / 构建 / git)的 cwd;②argv 里指向用户域
    /// (/Users 下)的绝对路径引用。未分类进程的 cwd 不发——守护进程的家目录
    /// cwd 不该保护整个家目录下的项目。
    public static func entries(
        from samples: [CleanActivitySample],
        home: String? = nil
    ) -> [CleanActivityEntry] {
        var byPath: [String: CleanActivityReason] = [:]

        func add(_ path: String, _ reason: CleanActivityReason) {
            byPath[path, default: []].formUnion(reason)
        }

        for sample in samples {
            let base = sample.executablePath.map { ($0 as NSString).lastPathComponent }
            var reason: CleanActivityReason = []
            if let base {
                if shellExecutables.contains(base) {
                    reason.insert(.terminal)
                } else if buildExecutables.contains(base) {
                    reason.insert(.build)
                } else if gitExecutables.contains(base) {
                    reason.insert(.git)
                }
            }
            // 未分类进程:cwd 不发(见函数注释),但 argv 引用仍然算数。
            if !reason.isEmpty, let cwd = normalizedAbsolute(sample.cwd) {
                add(cwd, reason)
            }
            for token in sample.argv {
                guard token.hasPrefix("/Users/"), token.count > "/Users".count else { continue }
                add(token, .referenced)
            }
            // 第四路(p6-cleaner/02):AI 服务进程在场 → home 锚上的组作用域标记。
            if let home, isAIServiceProcess(sample) {
                add(normalizedAbsolute(home) ?? home, .aiService)
            }
        }
        return byPath
            .map { CleanActivityEntry(path: $0.key, reasons: $0.value) }
            .sorted { $0.path < $1.path }
    }

    /// 可执行路径基名命中,或(路径受限时)argv[0] 基名命中。
    static func isAIServiceProcess(_ sample: CleanActivitySample) -> Bool {
        if let base = sample.executablePath.map({ ($0 as NSString).lastPathComponent }),
           aiServiceExecutables.contains(base) {
            return true
        }
        if let first = sample.argv.first.map({ ($0 as NSString).lastPathComponent }) {
            return aiServiceExecutables.contains(first)
        }
        return false
    }

    private static func normalizedAbsolute(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/") else { return nil }
        var p = path
        while p.count > 1, p.hasSuffix("/") {
            p.removeLast()
        }
        return p.isEmpty ? nil : p
    }
}

/// 在用判定的消费面:给定候选的保护路径,活动条目里有没有落进来的。
public enum CleanInUse {
    /// 候选的保护路径(mcp-clean/01 提公共:界面组选与 MCP 求交同口径单出处)——
    /// 项目产物按**项目目录**判(产物直接父目录),其余按候选自身路径判。
    public static func protectionPath(for candidate: JunkCandidate) -> String {
        candidate.group == .projectArtifacts
            ? (candidate.path as NSString).deletingLastPathComponent
            : candidate.path
    }

    /// 项目产物传**项目目录**(活动在项目根 = 保护整个项目的全部产物);
    /// 其他候选传自身路径(活动落在候选之内 = 在用)。
    /// - Returns: 命中的原因并集;无活动覆盖返回 nil(不在用)。
    public static func reasons(protectingPath path: String, entries: [CleanActivityEntry]) -> CleanActivityReason? {
        var merged: CleanActivityReason = []
        let base = PathNormalization.normalize(path)
        for entry in entries {
            let target = entry.path
            if target == base || target.hasPrefix(base + "/") {
                merged.formUnion(entry.reasons)
            }
        }
        return merged.isEmpty ? nil : merged
    }

    /// 组感知判定(p6-cleaner/02 起清单侧走这里;MCP 侧自 p7-cleaner/11 起经
    /// `isSafeAutoSelectable` 也走这里):路径前缀判定之上,AI 组额外吃 `.aiService` 标记
    /// (条目挂在 home 锚上,路径不参与匹配——ollama 服务进程的 cwd/argv 里没有任何
    /// 用户路径,前缀匹配表达不了)。
    /// - Returns: 命中的原因并集;无活动覆盖返回 nil(不在用)。
    public static func reasons(
        for candidate: JunkCandidate,
        entries: [CleanActivityEntry]
    ) -> CleanActivityReason? {
        var merged = reasons(protectingPath: protectionPath(for: candidate), entries: entries) ?? []
        if candidate.group == .aiModels,
           entries.contains(where: { $0.reasons.contains(.aiService) }) {
            merged.insert(.aiService)
        }
        return merged.isEmpty ? nil : merged
    }

    /// 项目产物「近期活动」的窗口(p7-cleaner/11):产物自己的目录里、或它所在的项目里,7 天内有
    /// 文件变动 = 近期。与系统级条目的「满 7 天」同一个天数、两回事:那边是给系统日志排年龄,
    /// 这边是怕清掉正在做的项目还要用的产物。
    public static let recentActivityWindow: TimeInterval = 7 * 86400

    /// 「近 N 天有活动」里的 N:按窗口换算成整天。文案从这个数出,免得窗口改了、字面还说 7 天。
    public static var recentActivityDays: Int {
        Int(recentActivityWindow / 86400)
    }

    /// 「近 N 天有活动」:清单行的小标、各处提示、MCP 文案共用这一句。
    public static var recentActivityTitle: String {
        "近 \(recentActivityDays) 天有活动"
    }

    /// 自动勾选资格 =「可安全清理」档 ∧ 非在用 ∧ 项目产物不在近期活动(p6-review-fixes
    /// 提公共、p7-cleaner/11 加第三项:此前总览 safe 段 / 一键清理 / 清单组选两分支 / 项目大卡
    /// 组内勾选、以及 AI 经 MCP 的列清单与清理各写一遍这条合取,改口径要改多处、漏一处就打架)。
    /// 「先检查」档、在用保护项、近期有活动或读不到变动时间的项目产物,永远不进任何自动勾选;
    /// 手动勾的不受这条限制。在用判定走上面的组感知版(与清单灰行 / 删除计划同口径)。
    /// 资格随 `now` 现算,不缓存:候选可以随扫描结果放几天,扫描时算的布尔值会过时。
    public static func isSafeAutoSelectable(
        _ candidate: JunkCandidate,
        entries: [CleanActivityEntry],
        now: TimeInterval
    ) -> Bool {
        candidate.tier == .safe
            && reasons(for: candidate, entries: entries) == nil
            && candidate.artifactActivity(now: now) == .quiet
    }
}

/// 项目产物的近期活动(p7-cleaner/11;GLOSSARY「近期活动」):产物自己的目录里、或它所在的
/// 项目里,最近有没有文件变动。
public enum ArtifactActivity: Sendable, Equatable {
    /// 窗口之内有过变动:默认不勾。
    case recent
    /// 两头都在窗口之外:按档位。
    case quiet
    /// 产物自己的改动时间读不到、项目也不在近 7 天内(旧版的扫描结果、子树没扫全、目录里只有空目录):
    /// 不知道,
    /// 按最近的对待——默认不勾,界面上如实说「改动时间未知」,不冒充「近期」。
    case unknown
}

public extension JunkCandidate {
    /// 只有项目产物有近期活动这回事;别的分组恒为 `.quiet`。
    /// 看两头:产物自己的目录(`artifactNewestChangeEpoch`),和它所在的项目(项目年龄
    /// `newestChangeEpoch`,不含产物子树)。任一在窗口之内就是近期——只看产物自己的话,今天还在改、
    /// 依赖却是两周前装的项目会被自动勾上,正是票面目标句说不该发生的事。
    /// 产物自己的时间读不到、项目也不在窗口之内 = `.unknown`:项目旧也补不上,产物有没有在动仍然不知道。
    func artifactActivity(now: TimeInterval) -> ArtifactActivity {
        guard group == .projectArtifacts else { return .quiet }
        // 改动时间在未来(时钟回拨、拷贝保留了时间)也算近期:now - newest 是负数,落进窗口内。
        if let project = newestChangeEpoch, now - project < CleanInUse.recentActivityWindow {
            return .recent
        }
        guard let own = artifactNewestChangeEpoch else { return .unknown }
        return now - own < CleanInUse.recentActivityWindow ? .recent : .quiet
    }
}

/// 近期活动在清单行上的小标文案(单出处:界面照抄,不另造句)。
public struct ArtifactActivityLabel: Sendable, Equatable {
    public let title: String
    /// 悬停说明:只陈述这条目是什么样的事实。
    public let help: String

    init(_ title: String, _ help: String) {
        self.title = title
        self.help = help
    }
}

public extension ArtifactActivity {
    /// 行上名称后的小标:近期的与读不到变动时间的各说各的(「未知」不冒充「近期」);
    /// 窗口之外的、以及没有这个概念的分组不出小标(nil)。
    var label: ArtifactActivityLabel? {
        switch self {
        case .recent:
            ArtifactActivityLabel(
                CleanInUse.recentActivityTitle,
                "产物自己的目录里、或它所在的项目里,\(CleanInUse.recentActivityDays) 天内有文件变动:默认不勾,不进一键清理;看过了可以手动勾选"
            )
        case .unknown:
            ArtifactActivityLabel(
                "改动时间未知",
                "产物自己的目录里读不到任何文件的改动时间(旧版的扫描结果,或里面只有空目录):按最近的对待,默认不勾;重新扫描可更新"
            )
        case .quiet:
            nil
        }
    }
}
