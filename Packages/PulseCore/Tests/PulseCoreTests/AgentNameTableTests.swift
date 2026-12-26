@testable import PulseCore
import XCTest

/// AI 助手识别表(agent-lineage-badge/01 自 app target 的 AgentEnergyTable 上移;
/// 表由 p3-root-mcp/04 建):内置表的匹配口径。干扰项实案来自真机快照(2026-10-27):
/// CursorUIViewService / UserEventAgent / ContextStoreAgent 是 Apple 系统进程,
/// 不许被前缀扫进助手。能耗卡与下钻进程行共用这一张表,匹配规则只在这里钉一次。
final class AgentNameTableTests: XCTestCase {
    func testCursorExactMatchGuardsAgainstSystemLookalikes() {
        XCTAssertNil(AgentNameTable.agent(for: "CursorUIViewService")) // Apple 系统服务
        XCTAssertEqual(AgentNameTable.agent(for: "Cursor"), "Cursor")
        XCTAssertEqual(AgentNameTable.agent(for: "Cursor Helper (GPU)"), "Cursor")
    }

    func testRaycastBundleIdStyleNameMatches() {
        XCTAssertEqual(AgentNameTable.agent(for: "Raycast"), "Raycast")
        XCTAssertEqual(AgentNameTable.agent(for: "com.raycast.macos.Pasteboard"), "Raycast")
    }

    func testMatchingIsCaseInsensitive() {
        XCTAssertEqual(AgentNameTable.agent(for: "OLLAMA"), "Ollama")
        XCTAssertEqual(AgentNameTable.agent(for: "ZCode Helper (Renderer)"), "ZCode")
    }

    /// 命令行 claude 写全名「Claude Code」(与能耗卡、会话卡卡头同一个叫法);Claude 桌面 App
    /// 的 Helper 仍归「Claude」。
    func testCommandLineClaudeIsNamedInFull() {
        XCTAssertEqual(AgentNameTable.agent(for: "claude"), "Claude Code")
        XCTAssertEqual(AgentNameTable.agent(for: "CLAUDE"), "Claude Code")
        XCTAssertEqual(AgentNameTable.agent(for: "Claude Helper"), "Claude")
        XCTAssertEqual(AgentNameTable.agent(for: "Claude Helper (GPU)"), "Claude")
    }

    func testOpenCodeMatchesWithOrWithoutExeSuffix() {
        // bun 安装布局下可执行名是 opencode.exe(agent-opencode/01 实测)。
        XCTAssertEqual(AgentNameTable.agent(for: "opencode"), "OpenCode")
        XCTAssertEqual(AgentNameTable.agent(for: "opencode.exe"), "OpenCode")
    }

    func testOrdinaryProcessNamesAreNotMatched() {
        for name in ["kernel_task", "WindowServer", "UserEventAgent", "ContextStoreAgent", "zsh", "node", "rustc", ""] {
            XCTAssertNil(AgentNameTable.agent(for: name), name)
        }
    }
}
