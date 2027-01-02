import Foundation

// Claude Code 会话"正在做什么"(phone-view/12):状态钩子每次事件记一个词,这里决定怎么显示。

public struct ClaudeActivity: Equatable, Sendable {
    public let word: String
    public let at: Date

    public init(word: String, at: Date) {
        self.word = word
        self.at = at
    }

    /// 超过这么久没有新事件就当过期。
    public static let lifetime: TimeInterval = 3600

    /// 以会话注册表的状态为准:已经空闲的会话(含被打断的)只保留"做完了"。
    public static func resolve(
        status: String, activity: ClaudeActivity?, now: Date
    ) -> (state: String, activity: String?) {
        guard let activity, now.timeIntervalSince(activity.at) < lifetime else { return (status, nil) }
        if status == "idle" {
            return (status, activity.word == "done" ? activity.word : nil)
        }
        if activity.word == "done" {
            return (status, nil)
        }
        return (activity.word == "asking" ? "waiting" : status, activity.word)
    }
}

/// 往 Claude Code 的 settings.json 里装 / 卸状态钩子。只动自己那几条。
public enum ClaudeActivityHooks {
    public struct UnreadableSettings: Error {}

    public static let scriptName = "claude-activity-hook.sh"
    private static let toolEvents = ["PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest"]
    private static let plainEvents = ["UserPromptSubmit", "Stop"]

    public static func install(into settings: Data?, command: String) throws -> Data {
        var root = try object(settings)
        var hooks = try hooksSection(root)
        for event in toolEvents + plainEvents {
            var groups = try withoutOurs(hooks[event])
            var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 5]]]
            if toolEvents.contains(event) {
                group["matcher"] = "*"
            }
            groups.append(group)
            hooks[event] = groups
        }
        root["hooks"] = hooks
        return try encode(root)
    }

    public static func remove(from settings: Data?) throws -> Data {
        var root = try object(settings)
        var hooks = try hooksSection(root)
        for event in toolEvents + plainEvents where hooks[event] != nil {
            let groups = try withoutOurs(hooks[event])
            hooks[event] = groups.isEmpty ? nil : groups
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks
        return try encode(root)
    }

    private static func object(_ data: Data?) throws -> [String: Any] {
        guard let data, !data.isEmpty else { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UnreadableSettings()
        }
        return root
    }

    private static func hooksSection(_ root: [String: Any]) throws -> [String: Any] {
        guard let value = root["hooks"] else { return [:] }
        guard let hooks = value as? [String: Any] else { throw UnreadableSettings() }
        return hooks
    }

    private static func withoutOurs(_ value: Any?) throws -> [[String: Any]] {
        guard let value else { return [] }
        guard let groups = value as? [[String: Any]] else { throw UnreadableSettings() }
        return groups.compactMap { group in
            guard let hooks = group["hooks"] as? [[String: Any]] else { return group }
            let others = hooks.filter { !(($0["command"] as? String)?.contains(scriptName) ?? false) }
            if others.count == hooks.count {
                return group
            }
            return others.isEmpty ? nil : group.merging(["hooks": others]) { _, new in new }
        }
    }

    private static func encode(_ root: [String: Any]) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    /// 钩子脚本本体。不能往标准输出写任何东西,任何失败都以 0 退出。
    public static let script = #"""
    #!/bin/sh
    # Pulse 写入的 Claude Code 状态钩子。每个事件跑一次即止(上限 5 秒,见 settings.json);
    # 在 Pulse 里关掉开关时连同本文件一起删除。只记一个状态词,不记命令、输出和提示词。
    dir="$(dirname "$0")/claude-activity"
    input=$(cat)
    get() { printf '%s' "$input" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null; }
    session=$(get session_id) || exit 0
    case "$session" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
    tool=$(get tool_name) || tool=
    is_test() {
      get tool_input.command | grep -qE '(^|[;&| ])(xcodebuild .*test|swift test|pytest|vitest|jest|go test|cargo test|(npm|bun|pnpm|yarn)( run)? test|sh scripts/(test|check)\.sh|[^ ]*gradlew [^;&|]*[Tt]est)'
    }
    event=$(get hook_event_name) || exit 0
    case "$event" in
      PermissionRequest) word=asking ;;
      PreToolUse)
        case "$tool" in
          AskUserQuestion|ExitPlanMode) word=asking ;;
          Read|Grep|Glob|LSP|NotebookRead) word=reading ;;
          WebSearch|WebFetch) word=searching ;;
          Edit|Write|MultiEdit|NotebookEdit) word=editing ;;
          Bash) if is_test; then word=testing; else word=working; fi ;;
          *) word=working ;;
        esac ;;
      PostToolUse) if [ "$tool" = Bash ] && is_test; then word=testsPassed; else word=thinking; fi ;;
      PostToolUseFailure) if [ "$tool" = Bash ] && is_test; then word=testsFailed; else word=failed; fi ;;
      UserPromptSubmit) word=thinking ;;
      Stop) word=done ;;
      *) exit 0 ;;
    esac
    mkdir -p "$dir" 2>/dev/null && printf '%s' "$word" > "$dir/$session" 2>/dev/null
    exit 0
    """#
}
