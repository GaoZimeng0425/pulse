@testable import Pulse
import PulseCore
import XCTest

/// AI 助手能耗聚合(p3-root-mcp/04):聚合口径(纯函数钉死)。识别表本身的匹配规则
/// 随表上移核心包,断言在 PulseCoreTests.AgentNameTableTests(agent-lineage-badge/01:
/// 能耗卡与下钻进程行共用那一张表)。干扰项实案来自真机快照(2026-10-27):
/// CursorUIViewService / UserEventAgent / ContextStoreAgent 是 Apple 系统进程,
/// 不许被前缀扫进助手。
final class AgentEnergyTableTests: XCTestCase {
    func testGroupAggregatesByAgentWithProcessCount() {
        let grouped = AgentEnergyTable.group([
            (name: "ZCode", impact: 0.34),
            (name: "ZCode Helper (Renderer)", impact: 2289.31),
            (name: "ZCode Helper", impact: 120.0),
            (name: "zap-oss", impact: 33.67),
        ])
        XCTAssertEqual(grouped.count, 2)
        XCTAssertEqual(grouped[0].agent, "ZCode") // 降序榜首
        XCTAssertEqual(grouped[0].impact, 2409.65, accuracy: 0.001)
        XCTAssertEqual(grouped[0].processCount, 3)
        XCTAssertEqual(grouped[1].agent, "zap")
        XCTAssertEqual(grouped[1].processCount, 1)
    }

    func testNonAgentProcessesAreExcluded() {
        let grouped = AgentEnergyTable.group([
            (name: "kernel_task", impact: 13.04),
            (name: "WindowServer", impact: 1656.98),
            (name: "UserEventAgent", impact: 5.0),
            (name: "ContextStoreAgent", impact: 4.0),
        ])
        XCTAssertTrue(grouped.isEmpty)
    }
}
