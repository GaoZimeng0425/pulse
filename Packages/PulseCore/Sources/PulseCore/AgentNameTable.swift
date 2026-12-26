import Foundation

// MARK: - AI 助手识别表(p3-root-mcp/04 建;agent-lineage-badge/01 自 app target 上移)

/// v1 内置口径(票面拍板:内置表,用户可配留后):进程名 → 助手显示名。
/// 匹配大小写不敏感;exact 档防误伤——Apple 系统的 CursorUIViewService /
/// UserEventAgent / ContextStoreAgent 不是助手,不许被前缀扫进去。
/// 两处消费、判定只有这一份:能耗卡把进程能耗归到助手头上(`AgentEnergyTable.group`),
/// 下钻进程行标「由哪个助手拉起」(`AgentAncestryQuery`)。表外进程两处都不认。
public enum AgentNameTable {
    public struct Entry: Sendable, Equatable {
        public enum Match: Sendable {
            case prefix
            case exact
        }

        public let pattern: String
        public let match: Match
        public let agent: String

        public init(pattern: String, match: Match, agent: String) {
            self.pattern = pattern
            self.match = match
            self.agent = agent
        }
    }

    public static let entries: [Entry] = [
        Entry(pattern: "zcode", match: .prefix, agent: "ZCode"),
        Entry(pattern: "zap-", match: .prefix, agent: "zap"),
        // 命令行 claude 写全名「Claude Code」(与会话卡的卡头同一个叫法)。Claude 桌面 App 的
        // Helper 名字里带 Helper、条目排在前面先命中,仍归「Claude」;它的主进程与命令行同名,
        // 按进程名分不开,落在后一条里。
        Entry(pattern: "claude helper", match: .prefix, agent: "Claude"),
        Entry(pattern: "claude", match: .prefix, agent: "Claude Code"),
        Entry(pattern: "ollama", match: .prefix, agent: "Ollama"),
        Entry(pattern: "cursor", match: .exact, agent: "Cursor"),
        Entry(pattern: "cursor helper", match: .prefix, agent: "Cursor"),
        Entry(pattern: "raycast", match: .prefix, agent: "Raycast"),
        Entry(pattern: "com.raycast.", match: .prefix, agent: "Raycast"),
        Entry(pattern: "codex", match: .prefix, agent: "Codex"),
        Entry(pattern: "gemini", match: .prefix, agent: "Gemini"),
        Entry(pattern: "copilot", match: .prefix, agent: "GitHub Copilot"),
        // opencode.exe 也命中(bun 安装布局下的可执行名,agent-opencode/01 实测)。
        Entry(pattern: "opencode", match: .prefix, agent: "OpenCode"),
    ]

    /// 进程名 → 助手显示名(表外 nil)。首个命中条目胜。
    public static func agent(for processName: String) -> String? {
        let lowered = processName.lowercased()
        return entries.first { entry in
            switch entry.match {
            case .prefix: lowered.hasPrefix(entry.pattern)
            case .exact: lowered == entry.pattern
            }
        }?.agent
    }
}
