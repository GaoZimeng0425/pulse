import Foundation

// MARK: - OpenCode 会话(agent-opencode/01)

//
// OpenCode 的会话与工具执行都归一个共享的后台服务进程所有(实测
// `…/@opencode/cli/bin/opencode.exe serve --service`,2026-12-25 v2.6.7),TUI 与
// `opencode run` 只是客户端——所以「在跑的实例」认客户端进程,不认服务。会话读数来自
// OpenCode 自己的会话库与配置文件(IO 缝在 app target);本文件只吃进程表 / 会话行 /
// 配置字节,单测全合成夹具。

/// 在跑的 OpenCode 客户端实例:一个持有会话的进程。
public struct OpenCodeInstance: Identifiable, Equatable, Sendable {
    /// 启动形态(会话块名称后那枚客观标签写的就是它)。忙闲不可知——会话库的状态列
    /// (time_busy / time_idle)实测全空,不拿形态冒充状态。
    public enum LaunchMode: String, Sendable {
        /// 全屏终端界面:无子命令,或只有参数 / 目录参数。
        case tui
        /// `opencode run`:一次性提交,进程随任务结束。
        case run
        /// `opencode mini`:极简交互界面。
        case mini
        /// `opencode acp`:Agent Client Protocol 服务端(编辑器驱动)。
        case acp

        /// 芯片上的写法:交互界面写 TUI,其余原样写子命令。
        public var label: String {
            switch self {
            case .tui: "TUI"
            case .run: "run"
            case .mini: "mini"
            case .acp: "acp"
            }
        }

        /// 芯片悬停说明:这种形态是什么、进程何时退出(与 `label` 同处,新增形态时一处补全)。
        public var help: String {
            switch self {
            case .tui: "启动形态:终端界面"
            case .run: "启动形态:一次性提交(opencode run),任务结束进程即退出"
            case .mini: "启动形态:极简界面"
            case .acp: "启动形态:编辑器的 Agent Client Protocol 服务端"
            }
        }
    }

    public let pid: pid_t
    /// 进程工作目录;受限读不到为 nil(此时无法对应到会话)。
    public let cwd: String?
    /// 完整 argv(含 argv[0])。
    public let argv: [String]
    /// 进程启动时刻;读不到为 nil。
    public let startTime: Date?
    public let mode: LaunchMode

    public var id: pid_t {
        pid
    }

    public init(pid: pid_t, cwd: String?, argv: [String], startTime: Date?, mode: LaunchMode) {
        self.pid = pid
        self.cwd = cwd
        self.argv = argv
        self.startTime = startTime
        self.mode = mode
    }
}

/// 实例识别(纯函数):心跳快照 → 在跑的 OpenCode 客户端。
public enum OpenCodeInstanceDetector {
    public static func detect(in processes: [RawProcess]) -> [OpenCodeInstance] {
        processes.compactMap { process in
            guard isOpenCodeExecutable(process.executablePath), !process.argv.isEmpty,
                  let mode = launchMode(arguments: Array(process.argv.dropFirst()))
            else { return nil }
            return OpenCodeInstance(
                pid: process.pid,
                cwd: process.cwd,
                argv: process.argv,
                startTime: process.startTime,
                mode: mode
            )
        }
    }

    /// 可执行名判定:basename 去掉 `.exe` 后等于 `opencode`(大小写不敏感)。bun 安装
    /// 布局下可执行叫 `opencode.exe`;名字里带 opencode 的别的程序(包装脚本、
    /// 同名 App 的 Helper)不算。
    static func isOpenCodeExecutable(_ path: String?) -> Bool {
        guard var name = path.map({ ($0 as NSString).lastPathComponent.lowercased() }) else { return false }
        if name.hasSuffix(".exe") {
            name.removeLast(".exe".count)
        }
        return name == "opencode"
    }

    /// argv[0] 之后的第一项 → 启动形态;nil = 不是持有会话的客户端。
    ///
    /// 用白名单而不是排除 `serve`:后台服务(`serve`)与一批短命子命令(`service` /
    /// `session` / `upgrade` / `auth` …)都不该在会话卡里闪一下——白名单让将来新增的
    /// 子命令默认不算实例。目录参数(`opencode .` / `opencode ~/x`)按 TUI 处理:
    /// 含路径分隔符或就是 `.` / `..` 的第一项只会是目录,子命令都是裸单词。
    static func launchMode(arguments: [String]) -> OpenCodeInstance.LaunchMode? {
        guard let first = arguments.first else { return .tui }
        if first.hasPrefix("-") {
            return .tui
        }
        switch first {
        case "run": return .run
        case "mini": return .mini
        case "acp": return .acp
        default:
            return first.contains("/") || first == "." || first == ".." ? .tui : nil
        }
    }
}

// MARK: - 模型引用与三级解析

/// 模型引用:提供方 / 模型 id / variant(推理档位)。
public struct OpenCodeModelRef: Equatable, Sendable {
    public let providerID: String?
    public let modelID: String
    public let variant: String?

    public init(providerID: String? = nil, modelID: String, variant: String? = nil) {
        self.providerID = providerID
        self.modelID = modelID
        self.variant = variant
    }

    /// 显示名:模型 id,带 variant 时后接 `#variant`(OpenCode 自己的写法)。提供方不进
    /// 显示名——同一模型经不同提供方接入时 id 相同,提供方只影响计费。
    public var displayName: String {
        variant.map { "\(modelID)#\($0)" } ?? modelID
    }

    /// 会话库 `model` 列:`{"id","providerID","variant"?}`。缺 id / 畸形 → nil(不猜)。
    public static func parse(sessionJSON: String) -> OpenCodeModelRef? {
        guard let data = sessionJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let modelID = trimmedNonBlank(object["id"] as? String)
        else { return nil }
        return OpenCodeModelRef(
            providerID: trimmedNonBlank(object["providerID"] as? String),
            modelID: modelID,
            variant: trimmedNonBlank(object["variant"] as? String)
        )
    }

    /// `provider/model[#variant]` 写法(CLI 参数 / 配置的 `model`)。没有模型 id → nil;
    /// 只给模型名(无 `/`)也认。
    public static func parse(reference: String) -> OpenCodeModelRef? {
        guard var rest = trimmedNonBlank(reference) else { return nil }
        var variant: String?
        if let hash = rest.firstIndex(of: "#") {
            variant = trimmedNonBlank(String(rest[rest.index(after: hash)...]))
            rest = String(rest[..<hash])
        }
        if let slash = rest.firstIndex(of: "/") {
            guard let modelID = trimmedNonBlank(String(rest[rest.index(after: slash)...])) else { return nil }
            return OpenCodeModelRef(
                providerID: trimmedNonBlank(String(rest[..<slash])),
                modelID: modelID,
                variant: variant
            )
        }
        guard let modelID = trimmedNonBlank(rest) else { return nil }
        return OpenCodeModelRef(modelID: modelID, variant: variant)
    }
}

/// 去首尾空白(含换行),空串 → nil。模型引用与会话文本共用这一把尺。
private func trimmedNonBlank(_ string: String?) -> String? {
    guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
    }
    return trimmed
}

/// 模型名三级解析(先命中先用):CLI 参数 → 会话库 → 配置默认值。
public enum OpenCodeModelResolver {
    /// 来源(测试断言与排障日志用;界面只显示模型名)。
    public enum Source: String, Equatable, Sendable {
        /// `opencode run` 的模型参数。
        case cliFlag
        /// 会话库 `session_v2.model` 列。
        case session
        /// 配置文件的顶层 `model`。
        case config
    }

    /// 一次解析的结果:模型 + 它来自哪一级。
    public struct Resolution: Equatable, Sendable {
        public let model: OpenCodeModelRef
        public let source: Source

        public init(model: OpenCodeModelRef, source: Source) {
            self.model = model
            self.source = source
        }

        public var displayName: String {
            model.displayName
        }
    }

    /// `run` 的模型参数:`--model X` / `--model=X` / `-m X`。只有 run 形态有这个参数
    /// (顶层 TUI 命令没有),其余形态一律 nil。
    public static func cliFlag(in instance: OpenCodeInstance) -> OpenCodeModelRef? {
        guard instance.mode == .run, instance.argv.count > 2 else { return nil }
        // 逐项看而不是在拼接后的命令行里找子串:提示词正文里的 "--model" 字样不是独立
        // 的一项,不会误中。
        let arguments = Array(instance.argv.dropFirst(2))
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--model" || argument == "-m" {
                guard index + 1 < arguments.count else { return nil }
                return OpenCodeModelRef.parse(reference: arguments[index + 1])
            }
            if argument.hasPrefix("--model=") {
                return OpenCodeModelRef.parse(reference: String(argument.dropFirst("--model=".count)))
            }
            index += 1
        }
        return nil
    }
}

// MARK: - 会话行

/// 会话库一行的原始列:读源按列名取值,缺列 / NULL = nil(校验与折算在内核——
/// schema 是 OpenCode 的私有演进物,表里少一列不该让读盘层崩)。
public struct OpenCodeSessionColumns: Equatable, Sendable {
    public var id: String?
    public var parentID: String?
    public var directory: String?
    public var title: String?
    /// agent 名(build / explore / 用户插件自带的角色)。
    public var agent: String?
    /// `model` 列原文(JSON)。
    public var model: String?
    public var createdMs: Int64?
    public var updatedMs: Int64?
    public var archivedMs: Int64?
    public var inputTokens: Int64?
    public var outputTokens: Int64?
    public var reasoningTokens: Int64?
    public var cacheReadTokens: Int64?
    public var cacheWriteTokens: Int64?

    public init(
        id: String? = nil,
        parentID: String? = nil,
        directory: String? = nil,
        title: String? = nil,
        agent: String? = nil,
        model: String? = nil,
        createdMs: Int64? = nil,
        updatedMs: Int64? = nil,
        archivedMs: Int64? = nil,
        inputTokens: Int64? = nil,
        outputTokens: Int64? = nil,
        reasoningTokens: Int64? = nil,
        cacheReadTokens: Int64? = nil,
        cacheWriteTokens: Int64? = nil
    ) {
        self.id = id
        self.parentID = parentID
        self.directory = directory
        self.title = title
        self.agent = agent
        self.model = model
        self.createdMs = createdMs
        self.updatedMs = updatedMs
        self.archivedMs = archivedMs
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
    }
}

/// 一个会话的 token 用量(五桶,OpenCode 会话库的原生分列)。
public struct OpenCodeTokenCounts: Equatable, Sendable {
    public let input: Int
    public let output: Int
    public let reasoning: Int
    public let cacheRead: Int
    public let cacheWrite: Int

    public init(input: Int = 0, output: Int = 0, reasoning: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input
        self.output = output
        self.reasoning = reasoning
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }

    /// 输入侧:不含缓存的输入 + 缓存读 + 缓存写(提示词侧读到的全部 token)。
    public var promptTotal: Int {
        input + cacheRead + cacheWrite
    }

    /// 输出侧:输出 + 推理。
    public var completionTotal: Int {
        output + reasoning
    }

    public var total: Int {
        promptTotal + completionTotal
    }
}

/// 会话库一行(顶层会话或子会话)。
public struct OpenCodeSessionRecord: Identifiable, Equatable, Sendable {
    public let id: String
    /// 父会话 id;顶层会话为 nil。
    public let parentID: String?
    public let directory: String
    /// 会话标题(单行、截到 `titleLimit`;空 → nil)。
    public let title: String?
    public let agent: String?
    public let model: OpenCodeModelRef?
    public let createdAt: Date?
    public let updatedAt: Date?
    public let isArchived: Bool
    public let tokens: OpenCodeTokenCounts

    /// 标题上限(与会话块的任务摘要同一口径)。
    public static let titleLimit = 120

    /// 列 → 行。缺 id 或 directory 的行丢弃:没有它们既认不出会话,也对不上进程的
    /// 工作目录。其余字段缺就缺着(nil),不拿默认值冒充读数;token 负值钳 0。
    public init?(columns: OpenCodeSessionColumns) {
        guard let id = trimmedNonBlank(columns.id), let directory = trimmedNonBlank(columns.directory) else {
            return nil
        }
        self.id = id
        parentID = trimmedNonBlank(columns.parentID)
        self.directory = directory
        title = Self.sanitizedTitle(columns.title)
        agent = trimmedNonBlank(columns.agent)
        model = columns.model.flatMap(OpenCodeModelRef.parse(sessionJSON:))
        createdAt = columns.createdMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
        updatedAt = columns.updatedMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
        isArchived = columns.archivedMs != nil
        tokens = OpenCodeTokenCounts(
            input: Self.count(columns.inputTokens),
            output: Self.count(columns.outputTokens),
            reasoning: Self.count(columns.reasoningTokens),
            cacheRead: Self.count(columns.cacheReadTokens),
            cacheWrite: Self.count(columns.cacheWriteTokens)
        )
    }

    private static func count(_ value: Int64?) -> Int {
        guard let value, value > 0 else { return 0 }
        return Int(value)
    }

    /// 标题清洗:换行折空格、去首尾空白、截到上限——它出现在会话块的摘要行,只占一行。
    static func sanitizedTitle(_ raw: String?) -> String? {
        guard let trimmed = trimmedNonBlank(raw) else { return nil }
        return String(trimmed.replacingOccurrences(of: "\n", with: " ").prefix(titleLimit))
    }
}

// MARK: - 配置默认模型

/// 配置文件的 `model` 读取与候选路径推导(纯逻辑;读盘在 IO 缝)。
public enum OpenCodeConfig {
    /// 同一目录下的两种文件名;`.json` 在前只是约定,两者并存时官方未定义先后。
    public static let fileNames = ["opencode.json", "opencode.jsonc"]
    /// 向上找配置的层数上限:再深的目录树里放配置也不合理,封顶防病态路径。
    static let maxAncestors = 64

    /// 一份配置里 `model` 的结局。前两种都不是模型,但下一跳不同:`undefined` 接着看下一个
    /// 文件,`unresolved` 到此为止。
    public enum DefaultModelOutcome: Equatable, Sendable {
        /// 这个文件定不了 `model`:没写这个键(或写了 null),或整个文件不是 JSON。
        case undefined
        /// 写了 `model` 但这里解不出——替换语法(`{env:NAME}` / `{file:path}` 要用 OpenCode
        /// 自己进程的环境展开,这里无从得知)、不是字符串、引用串不合法。近者已定:结果未知,
        /// **不往远层回落**——回落会显示一个实际没生效的模型。
        case unresolved
        case model(OpenCodeModelRef)
    }

    /// 配置字节 → `model` 的结局。JSONC(注释、尾逗号) tolerated。
    public static func defaultModelOutcome(in data: Data) -> DefaultModelOutcome {
        guard let text = String(data: data, encoding: .utf8),
              let object = try? JSONSerialization.jsonObject(with: Data(stripJSONC(text).utf8)) as? [String: Any],
              let value = object["model"], !(value is NSNull) else { return .undefined }
        guard let raw = value as? String, !raw.contains("{") else { return .unresolved }
        return OpenCodeModelRef.parse(reference: raw).map(DefaultModelOutcome.model) ?? .unresolved
    }

    /// 配置字节 → 顶层 `model`;定不了与解不出都读作 nil(未知),不猜。
    public static func defaultModel(in data: Data) -> OpenCodeModelRef? {
        if case let .model(model) = defaultModelOutcome(in: data) {
            return model
        }
        return nil
    }

    /// 工作目录 → 项目级配置的候选路径,优先级高者在前、不含全局配置。官方覆盖顺序:
    /// 自工作目录向上逐级、近者覆盖远者;且**任一** `.opencode/` 里的配置覆盖**任一**
    /// 同级直接配置——所以先列全部 `.opencode/` 下的,再列全部直接的。相对路径 → 空。
    public static func candidatePaths(cwd: String) -> [String] {
        guard cwd.hasPrefix("/") else { return [] }
        let components = cwd.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let ancestors = (0 ... components.count).reversed().prefix(maxAncestors).map { level -> String in
            level == 0 ? "/" : "/" + components.prefix(level).joined(separator: "/")
        }
        let hidden = ancestors.flatMap { prefix in
            fileNames.map { joining(prefix, ".opencode", $0) }
        }
        let direct = ancestors.flatMap { prefix in
            fileNames.map { joining(prefix, $0) }
        }
        return hidden + direct
    }

    private static func joining(_ prefix: String, _ parts: String...) -> String {
        ([prefix == "/" ? "" : prefix] + parts).joined(separator: "/")
    }

    /// JSONC → JSON:去 `//` 与 `/* */` 注释、去 `}` / `]` 前的尾逗号。字符串内(含转义)
    /// 原样保留——注释掉的 `"model"` 与字符串里的逗号都不能被误改。
    static func stripJSONC(_ text: String) -> String {
        let characters = Array(text)
        var output: [Character] = []
        output.reserveCapacity(characters.count)
        var index = 0
        var inString = false

        // 从 start 起跳过空白与注释,停在第一个有效字符上。
        func nextSignificant(from start: Int) -> Int {
            var cursor = start
            while cursor < characters.count {
                let character = characters[cursor]
                if character.isWhitespace {
                    cursor += 1
                } else if character == "/", cursor + 1 < characters.count, characters[cursor + 1] == "/" {
                    while cursor < characters.count, characters[cursor] != "\n" { cursor += 1 }
                } else if character == "/", cursor + 1 < characters.count, characters[cursor + 1] == "*" {
                    cursor += 2
                    while cursor + 1 < characters.count,
                          !(characters[cursor] == "*" && characters[cursor + 1] == "/") {
                        cursor += 1
                    }
                    cursor = min(cursor + 2, characters.count)
                } else {
                    break
                }
            }
            return cursor
        }

        while index < characters.count {
            let character = characters[index]
            if inString {
                output.append(character)
                if character == "\\", index + 1 < characters.count {
                    output.append(characters[index + 1])
                    index += 2
                    continue
                }
                if character == "\"" { inString = false }
                index += 1
            } else if character == "\"" {
                inString = true
                output.append(character)
                index += 1
            } else if character == "," {
                let next = nextSignificant(from: index + 1)
                if next < characters.count, characters[next] == "}" || characters[next] == "]" {
                    index += 1 // 尾逗号:丢弃
                } else {
                    output.append(character)
                    index += 1
                }
            } else if character == "/" {
                let next = nextSignificant(from: index)
                if next > index {
                    index = next // 注释连同其后的空白一并跳过
                } else {
                    output.append(character)
                    index += 1
                }
            } else {
                output.append(character)
                index += 1
            }
        }
        return String(output)
    }
}

// MARK: - 会话块行与进程 → 会话

/// OpenCode 会话一行(会话块的数据):一个在跑的客户端实例。
public struct OpenCodeAgentSessionStatus: Identifiable, Equatable, Sendable {
    public let pid: pid_t
    /// 工作目录 basename(视图先经 `AgentSessionLocation` 折回主仓,折不出才用它)。
    public let projectName: String
    /// 会话所在目录:对上了会话取会话的,否则取进程工作目录。
    public let cwd: String
    public let mode: OpenCodeInstance.LaunchMode
    public let title: String?
    public let agentName: String?
    public let model: OpenCodeModelResolver.Resolution?
    /// 实例已运行秒数(进程启动时刻至本轮时刻;读不到启动时刻为 nil)。
    public let ageSeconds: TimeInterval?
    /// 对上的会话自身的 token 用量(不含子会话);没对上会话为 nil。
    public let tokens: OpenCodeTokenCounts?
    /// 对上的会话名下的子会话数。
    public let childSessionCount: Int

    public var id: pid_t {
        pid
    }

    /// Token 读数的注脚。两种空态分开写——没对上会话记录是「没查到」,对上了但还没有
    /// 用量是「尚无请求」;有用量时数值列给合计,这里分输入(含缓存读写)与输出。
    public var tokenCaption: String {
        guard let tokens else { return "未找到会话记录" }
        guard tokens.total > 0 else { return "尚无请求" }
        let input = AgentTokenFormat.short(tokens.promptTotal)
        let output = AgentTokenFormat.short(tokens.completionTotal)
        return "输入 \(input) · 输出 \(output)"
    }

    public init(
        pid: pid_t,
        projectName: String,
        cwd: String,
        mode: OpenCodeInstance.LaunchMode,
        title: String?,
        agentName: String?,
        model: OpenCodeModelResolver.Resolution?,
        ageSeconds: TimeInterval?,
        tokens: OpenCodeTokenCounts?,
        childSessionCount: Int
    ) {
        self.pid = pid
        self.projectName = projectName
        self.cwd = cwd
        self.mode = mode
        self.title = title
        self.agentName = agentName
        self.model = model
        self.ageSeconds = ageSeconds
        self.tokens = tokens
        self.childSessionCount = childSessionCount
    }
}

/// 进程 → 会话的对应,与会话块行的拼装(纯函数)。
public enum OpenCodeSessionAssembler {
    /// 会话创建时刻相对进程启动时刻的容差(秒):会话只会晚于进程启动,留 5 秒给
    /// 时钟读数精度与「毫秒截断成秒」的余量。
    public static let startTolerance: TimeInterval = 5

    /// 一个实例对应的会话。
    ///
    /// 候选 = 该实例工作目录下的顶层、未归档会话。优先取**进程启动后创建的**里最新
    /// 的一个(`opencode run` 与新开的 TUI 会话都是这样);一个也没有(续上的旧会话、
    /// `--continue`)就取最近被摸过的——那是在这个目录里、这个进程活着的时候最近有过
    /// 动静的会话。候选为空 → nil(这个实例还没有可对应的会话记录)。
    public static func session(
        for instance: OpenCodeInstance,
        among records: [OpenCodeSessionRecord]
    ) -> OpenCodeSessionRecord? {
        guard let cwd = instance.cwd else { return nil }
        let candidates = records.filter { $0.parentID == nil && !$0.isArchived && $0.directory == cwd }
        let bornAfterStart = candidates.filter { record in
            guard let created = record.createdAt else { return false }
            guard let start = instance.startTime else { return true }
            return created >= start.addingTimeInterval(-startTolerance)
        }
        if let newest = bornAfterStart.max(by: { $0.createdAt ?? .distantPast < $1.createdAt ?? .distantPast }) {
            return newest
        }
        return candidates.max(by: { $0.updatedAt ?? .distantPast < $1.updatedAt ?? .distantPast })
    }

    /// 模型三级:CLI 参数 → 会话库 → 配置默认值。先命中先用;来源随结果带出。
    public static func resolveModel(
        instance: OpenCodeInstance,
        record: OpenCodeSessionRecord?,
        configModelsByDirectory: [String: OpenCodeModelRef]
    ) -> OpenCodeModelResolver.Resolution? {
        if let flagged = OpenCodeModelResolver.cliFlag(in: instance) {
            return OpenCodeModelResolver.Resolution(model: flagged, source: .cliFlag)
        }
        if let fromSession = record?.model {
            return OpenCodeModelResolver.Resolution(model: fromSession, source: .session)
        }
        if let cwd = instance.cwd, let fromConfig = configModelsByDirectory[cwd] {
            return OpenCodeModelResolver.Resolution(model: fromConfig, source: .config)
        }
        return nil
    }

    /// 实例 × 会话行 × 各目录的配置默认值 → 会话块行,最新启动在前。工作目录读不到的
    /// 实例不出行:认不出它在哪个项目,对上也无从对起。
    public static func rows(
        instances: [OpenCodeInstance],
        records: [OpenCodeSessionRecord],
        configModelsByDirectory: [String: OpenCodeModelRef],
        now: Date
    ) -> [OpenCodeAgentSessionStatus] {
        instances.compactMap { instance in
            guard let cwd = instance.cwd else { return nil }
            let session = session(for: instance, among: records)
            return OpenCodeAgentSessionStatus(
                pid: instance.pid,
                projectName: (cwd as NSString).lastPathComponent,
                cwd: session?.directory ?? cwd,
                mode: instance.mode,
                title: session?.title,
                agentName: session?.agent,
                model: resolveModel(
                    instance: instance, record: session, configModelsByDirectory: configModelsByDirectory
                ),
                ageSeconds: instance.startTime.map { now.timeIntervalSince($0) },
                tokens: session?.tokens,
                childSessionCount: session.map { target in records.filter { $0.parentID == target.id }.count } ?? 0
            )
        }
        .sorted { lhs, rhs in
            // 最新启动在前 = 运行时长最短在前;读不到启动时刻的排最后。
            let left = lhs.ageSeconds ?? .infinity
            let right = rhs.ageSeconds ?? .infinity
            return left != right ? left < right : lhs.pid < rhs.pid
        }
    }
}

// MARK: - IO 缝与编排

/// 一份配置文件的位置与修改时间(清单项,不含内容)。
public struct OpenCodeConfigFileRef: Equatable, Sendable {
    public let path: String
    public let modifiedAt: Date

    public init(path: String, modifiedAt: Date) {
        self.path = path
        self.modifiedAt = modifiedAt
    }
}

/// OpenCode 读盘缝(Live 实现在 app target;单测注入假实现)。
public protocol OpenCodeSessionReading: Sendable {
    /// 这些目录下的会话行(顶层与子会话都要;顺序任意)。库缺失 / 表或列不识别 → 空。
    func opencodeSessions(in directories: [String]) -> [OpenCodeSessionRecord]
    /// 工作目录对应的配置文件清单(含全局;优先级高者在前)。只 stat、不读内容。
    func opencodeConfigCandidates(cwd: String) -> [OpenCodeConfigFileRef]
    /// 单个配置文件内容;缺失 / 不可读返回 nil。
    func opencodeConfigFile(atPath path: String) -> Data?
}

/// OpenCode 会话盘点编排(与 `AgentSessionCatalog` 平行):实例识别每轮都做(纯内存,
/// 进程表已在手上),读盘只在有实例时做、按 `refreshInterval` 节流。
/// - 没有在跑的实例 = 一个字节的 IO 都不做(绝大多数时候就是这样);
/// - 节流轮(两轮刷新之间)只重算行:实例下榜即时,时长照推进;
/// - 实例的目录集合变了(新目录里起了一个)不等间隔,当场查——新实例不该晚一个周期才上榜;
/// - 配置按「路径 + 修改时间」缓存:没改不重读;读不了的(权限 / 竞态)不进缓存,下轮再试
///   ——不把一次失败记成「这个文件没有 model」藏到它下次被改写为止。
public struct OpenCodeSessionCatalog: Sendable {
    /// 配置缓存项:修改时间 + `model` 的结局(定不了 / 解不出也缓存:那是文件当前的事实,
    /// 改写它才会变)。
    private struct ConfigCacheEntry: Sendable {
        let modifiedAt: Date
        let outcome: OpenCodeConfig.DefaultModelOutcome
    }

    public let refreshInterval: TimeInterval
    private var lastRefreshAt: Date?
    private var cachedDirectories: [String] = []
    private var cachedRecords: [OpenCodeSessionRecord] = []
    private var configModels: [String: OpenCodeModelRef] = [:]
    private var configCache: [String: ConfigCacheEntry] = [:]

    public init(refreshInterval: TimeInterval = 5) {
        self.refreshInterval = refreshInterval
    }

    /// 推进一轮:心跳快照 → 当前会话块行。
    public mutating func update(
        reader: any OpenCodeSessionReading,
        processes: [RawProcess],
        now: Date
    ) -> [OpenCodeAgentSessionStatus] {
        let instances = OpenCodeInstanceDetector.detect(in: processes)
        let directories = Set(instances.compactMap(\.cwd)).sorted()
        if directories.isEmpty {
            lastRefreshAt = nil
            cachedDirectories = []
            cachedRecords = []
            configModels = [:]
        } else {
            let refreshDue = lastRefreshAt.map { now.timeIntervalSince($0) >= refreshInterval } ?? true
            if refreshDue || directories != cachedDirectories {
                cachedRecords = reader.opencodeSessions(in: directories)
                var seenPaths = Set<String>()
                var models: [String: OpenCodeModelRef] = [:]
                for directory in directories {
                    models[directory] = configModel(cwd: directory, reader: reader, seenPaths: &seenPaths)
                }
                // 缓存整体换成本轮清单:目录换掉了,它的配置文件也就出缓存,不无限增长。
                configCache = configCache.filter { seenPaths.contains($0.key) }
                configModels = models
                cachedDirectories = directories
            }
            lastRefreshAt = now
        }
        return OpenCodeSessionAssembler.rows(
            instances: instances,
            records: cachedRecords,
            configModelsByDirectory: configModels,
            now: now
        )
    }

    /// 一个目录的配置默认模型:按优先级逐个看,第一个**定了** `model` 的文件说了算
    /// (后面的不必读——官方是合并语义,但近者已定,远者的同键不会生效)。定了却解不出
    /// (`{env:…}` 替换)也算定:返回未知,不拿远层的模型顶上。
    private mutating func configModel(
        cwd: String,
        reader: any OpenCodeSessionReading,
        seenPaths: inout Set<String>
    ) -> OpenCodeModelRef? {
        for candidate in reader.opencodeConfigCandidates(cwd: cwd) {
            seenPaths.insert(candidate.path)
            let outcome: OpenCodeConfig.DefaultModelOutcome
            if let cached = configCache[candidate.path], cached.modifiedAt == candidate.modifiedAt {
                outcome = cached.outcome
            } else if let data = reader.opencodeConfigFile(atPath: candidate.path) {
                outcome = OpenCodeConfig.defaultModelOutcome(in: data)
                configCache[candidate.path] = ConfigCacheEntry(modifiedAt: candidate.modifiedAt, outcome: outcome)
            } else {
                continue
            }
            switch outcome {
            case .undefined: continue // 这份定不了,接着看下一份
            case .unresolved: return nil
            case let .model(model): return model
            }
        }
        return nil
    }
}
