import Foundation
import PulseCore

/// 状态钩子的落盘一侧:装卸 ~/.claude/settings.json 里的条目,读脚本写下的状态词。
struct ClaudeActivityStore {
    private let folder = URL.applicationSupportDirectory.appending(path: "Pulse")
    private let settings = URL.homeDirectory.appending(path: ".claude/settings.json")
    /// 状态文件放这么久没更新就删。
    private static let retention: TimeInterval = 24 * 3600

    private var script: URL {
        folder.appending(path: ClaudeActivityHooks.scriptName)
    }

    private var records: URL {
        folder.appending(path: "claude-activity")
    }

    func install() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(ClaudeActivityHooks.script.utf8).write(to: script, options: .atomic)
        let quoted = script.path.replacingOccurrences(of: "'", with: "'\\''")
        try rewrite { try ClaudeActivityHooks.install(into: $0, command: "sh '\(quoted)' || true") }
    }

    func remove() throws {
        try rewrite(ClaudeActivityHooks.remove(from:))
        for url in [script, records] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    func read() -> [String: ClaudeActivity] {
        // 目录还没建 = 还没有任何事件。
        let files = (try? FileManager.default.contentsOfDirectory(
            at: records, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return files.reduce(into: [:]) { result, file in
            guard let at = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  let word = try? String(contentsOf: file, encoding: .utf8)
            else { return }
            if Date.now.timeIntervalSince(at) > Self.retention {
                try? FileManager.default.removeItem(at: file)
            } else {
                result[file.lastPathComponent] = ClaudeActivity(word: word, at: at)
            }
        }
    }

    /// 改之前留一份原样备份;settings.json 是软链时改它指向的文件。
    private func rewrite(_ change: (Data?) throws -> Data) throws {
        let target = settings.resolvingSymlinksInPath()
        let exists = FileManager.default.fileExists(atPath: target.path)
        let current = exists ? try Data(contentsOf: target) : nil
        let next = try change(current)
        if let current {
            try current.write(to: target.appendingPathExtension("pulse-backup"), options: .atomic)
        } else {
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true
            )
        }
        try next.write(to: target, options: .atomic)
    }
}
