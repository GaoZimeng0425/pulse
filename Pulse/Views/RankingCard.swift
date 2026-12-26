import AppKit
import PulseCore
import SwiftUI

// MARK: - 应用排行卡(工单 P0.6-05,参考文档 §2.3 应用排行卡 / OG "Busiest Right Now")

/// 组排行卡("当前最忙"):排行列表通用组件(RankingListCard / RankingListRow)上的
/// 组排行——行可点开组内进程(展开内容由调用方给:弹窗 = 下钻列表,主窗口 = 可排序
/// 进程表),悬停出「结束整组」。标题色随口径(CPU / 内存指标色)。
/// 取代原先"每组一张大卡"的形态(用户拍板)。
struct RankingCardView<Expanded: View>: View {
    enum Density {
        /// 主窗口:卡内边距 16、圆角 18、行首图标 24(取 RowMetrics 舒适档)。
        case regular
        /// 弹窗:卡内边距 12、圆角 12、图标 18、meter 收窄。
        case compact
    }

    var title = GroupRankingStyle.title
    let groups: [ProcessGroup]
    let metric: GroupCardMetric
    let cpuLeader: Double
    let memoryLeaderBytes: UInt64
    let expandedGroupIDs: Set<GroupIdentity>
    var density: Density = .regular
    /// 组列表为空时的卡内空态(首轮前 / 搜索无命中,由调用方给文案)。
    var emptyMessage = RankingEmptyMessage(title: "暂无活动组", detail: "首轮采样尚未完成,或系统极端空闲")
    /// 截断(ranking-limit/01):只列前 `RankingOverflow.limit` 名,末行按宿主行为处理溢出;
    /// nil = 不截(主窗口搜索命中、预览)。
    var overflow: RankingOverflow.Action?
    /// 项目行名称后的助手芯片取数(agent-lineage-badge/02):非项目组、或没有助手拉起的
    /// 进程时为 nil。缺省不出芯片(预览与不接数据的调用方)。
    var agentSummary: (ProcessGroup) -> GroupAgentSummary? = { _ in nil }
    let onToggle: (GroupIdentity) -> Void
    let onEndGroup: (ProcessGroup) -> Void
    @ViewBuilder let expandedContent: (ProcessGroup) -> Expanded

    var body: some View {
        let shown = overflow.map { RankingOverflow.split(groups, isExpanded: $0.isExpanded).shown } ?? groups[...]
        RankingListCard(
            title: title,
            accent: GroupRankingStyle.accent(metric),
            valueLabel: GroupRankingStyle.valueLabel(metric),
            isCompact: density == .compact,
            isEmpty: groups.isEmpty,
            emptyMessage: emptyMessage,
            overflow: overflow.flatMap { RankingOverflow.rowModel(total: groups.count, action: $0) }
        ) {
            // 按名次认行(list-position-id):排行每秒重排,按组认行时 List 底层表格把名次
            // 变化当成删行 + 插行,逐行重建 / 测高 / 重算焦点链(真机总览页开着 10%、滚动
            // 44%;探针 120 行每秒重排 4.9–8.9% → 2.4%)。按名次认行只刷新行内容;展开
            // 态按组 id 存在模型里,不受影响。
            ForEach(Array(shown.enumerated()), id: \.offset) { _, group in
                RankingGroupCell(
                    group: group,
                    metric: metric,
                    meterFraction: GroupRankingStyle.meterFraction(
                        group, metric: metric, cpuLeader: cpuLeader, memoryLeaderBytes: memoryLeaderBytes
                    ),
                    isExpanded: expandedGroupIDs.contains(group.id),
                    isCompact: density == .compact,
                    agentSummary: agentSummary(group),
                    onToggle: { onToggle(group.id) },
                    onEndGroup: { onEndGroup(group) },
                    expandedContent: { expandedContent(group) }
                )
            }
        }
    }
}

/// 组排行卡的口径派生(标题色 / 表头指标名 / meter 归一):整卡与原生列表逐行拼装共用。
enum GroupRankingStyle {
    static let title = "当前最忙"

    static func accent(_ metric: GroupCardMetric) -> Color {
        metric == .cpu ? Metric.cpu.accentColor : Metric.memory.accentColor
    }

    static func valueLabel(_ metric: GroupCardMetric) -> String {
        metric == .cpu ? "CPU" : "内存"
    }

    /// meter 榜首归一(工单 p0.6-ui-alignment/02 口径,随口径换指标)。
    static func meterFraction(
        _ group: ProcessGroup,
        metric: GroupCardMetric,
        cpuLeader: Double,
        memoryLeaderBytes: UInt64
    ) -> Double {
        switch metric {
        case .cpu:
            MeterNormalization.fraction(group.cpuPercent, leader: cpuLeader)
        case .memory:
            MeterNormalization.fraction(Double(group.memoryBytes), leader: Double(memoryLeaderBytes))
        }
    }
}

/// 组排行的一格:组行 + 展开时其下的组内进程(展开内容由调用方给)。
struct RankingGroupCell<Expanded: View>: View {
    let group: ProcessGroup
    let metric: GroupCardMetric
    let meterFraction: Double
    let isExpanded: Bool
    let isCompact: Bool
    /// 项目行的助手芯片数据(agent-lineage-badge/02);nil = 不出。
    var agentSummary: GroupAgentSummary?
    let onToggle: () -> Void
    let onEndGroup: () -> Void
    @ViewBuilder let expandedContent: () -> Expanded

    var body: some View {
        VStack(spacing: 4) {
            RankingRowView(
                group: group,
                metric: metric,
                meterFraction: meterFraction,
                isExpanded: isExpanded,
                isCompact: isCompact,
                agentSummary: agentSummary,
                onToggle: onToggle,
                onEndGroup: onEndGroup
            )
            if isExpanded {
                expandedContent()
                    .padding(.bottom, 6)
            }
        }
    }
}

/// 组排行行:通用行配方 + 交互——点行展开、悬停底色与「结束整组」、右键同入口。
/// 组 CPU% > 100%(StatusBadgeRules 同一阈值)时行尾 CPU 数值标红,名称后挂红色
/// chip 写组内最忙进程名——一眼看出是谁在吃(2026-10-30 用户拍板 B;此前的
/// "高负载"文字 chip 与数值圈红均已撤)。仅 CPU 口径(内存值不背 CPU 警示)。
/// agent-lineage-badge/02:项目行的名字紧跟一枚灰色 inline 芯片,写拉起组内进程的
/// AI 助手名——不用展开就看到谁在这个项目里干活;红色最忙进程芯片仍在名称区最右。
/// 点击结束只是请求确认。
struct RankingRowView: View {
    let group: ProcessGroup
    let metric: GroupCardMetric
    let meterFraction: Double
    let isExpanded: Bool
    let isCompact: Bool
    /// 项目行的助手芯片数据(由调用方从最近一轮采样算好);nil = 不出。
    var agentSummary: GroupAgentSummary?
    let onToggle: () -> Void
    let onEndGroup: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onToggle) {
            RankingListRow(
                name: group.name,
                subtitle: subtitle,
                bundlePath: group.bundlePath,
                tileSymbol: group.category.cardStyle.symbolName,
                tileColor: group.category.cardStyle.tileColor,
                meterFraction: meterFraction,
                tint: accent,
                valueText: valueText,
                alertsHighLoad: metric == .cpu
                    && StatusBadgeRules.groupBadge(cpuPercent: group.cpuPercent) != nil,
                valueColumn: .standard,
                isCompact: isCompact,
                nameChip: agentSummary.map { RankingNameChip(text: $0.chipText, help: $0.help) }
            ) {
                if let hotProcessName {
                    HotProcessChip(name: hotProcessName, compact: isCompact)
                }
            } trailing: {
                trailingControls
            }
            .background(
                isHovering || isExpanded ? Color.primary.opacity(0.05) : Color.clear,
                in: .rect(cornerRadius: 8)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("结束整组…", role: .destructive, action: onEndGroup)
        }
        .accessibilityLabel(
            "\(group.name),\(group.processes.count) 进程,\(valueText)"
                + (StatusBadgeRules.groupBadge(cpuPercent: group.cpuPercent) != nil ? ",高负载" : "")
                + (hotProcessName.map { ",最忙进程 \($0)" } ?? "")
        )
        .accessibilityHint(isExpanded ? "收起组内进程列表" : "展开组内进程列表")
    }

    /// 结束按钮只在悬停时可见(占位不变,行宽不跳);chevron 常驻指示展开态。
    private var trailingControls: some View {
        HStack(spacing: RankingListMetrics.trailingControlSpacing(compact: isCompact)) {
            Button(action: onEndGroup) {
                let side = RankingListMetrics.endButtonSize(compact: isCompact)
                Image(systemName: "xmark.octagon")
                    .font(.system(size: IconSize.inline, weight: .semibold))
                    .foregroundStyle(Surface.negative)
                    .frame(width: side, height: side)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .opacity(isHovering ? 1 : 0)
            .help("结束整组(需确认)")
            .accessibilityLabel("结束整组 \(group.name)")
            Image(systemName: "chevron.right")
                .font(.system(size: IconSize.inline, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 10)
        }
    }

    /// 最忙进程名:仅 CPU 口径行,阈值与数值标红同源(StatusBadgeRules)。
    private var hotProcessName: String? {
        metric == .cpu ? StatusBadgeRules.groupHotProcessName(group) : nil
    }

    private var valueText: String {
        switch metric {
        case .cpu: PulseFormat.cpuPercent(group.cpuPercent)
        case .memory: PulseFormat.memory(group.memoryBytes)
        }
    }

    /// 副文:进程数 + 另一指标(CPU 口径带内存,内存口径带 CPU%)。
    private var subtitle: String {
        switch metric {
        case .cpu: "\(group.processes.count) 进程 · \(PulseFormat.memory(group.memoryBytes))"
        case .memory: "\(group.processes.count) 进程 · CPU \(PulseFormat.cpuPercent(group.cpuPercent))"
        }
    }

    /// 行内强调色:CPU 口径走类别样式表(孤儿橙);内存口径换内存指标色,孤儿仍橙。
    private var accent: Color {
        if metric == .memory, group.category != .orphan {
            return Metric.memory.accentColor
        }
        return group.category.cardStyle.accentColor
    }
}

/// 组行最忙进程 chip(统一 ChipView 的 inline 形态):只写进程名不带图标省行宽。
/// 上限由 `StatusBadgeRules.hotProcessNameMaxLength` 按字数封顶,chip 取理想宽度
/// 不被压缩——宽度框(maxWidth)会贪占到上限、把组名挤成几个字(2026-10-30 用户
/// 反馈),所以不用。
struct HotProcessChip: View {
    let name: String
    let compact: Bool

    var body: some View {
        ChipView(text: name, tint: Surface.negative, profile: .inline)
    }
}

#Preview("排行卡") {
    let groups = [
        ProcessGroup(
            id: .app(bundlePath: "/Applications/Xcode.app"), name: "Xcode",
            processes: [], cpuPercent: 51.4, memoryBytes: 5_200_000_000
        ),
        ProcessGroup(
            id: .project(root: "/Users/x/work/octok-client", worktreeName: "main"),
            name: "octok-client @ main",
            processes: [], cpuPercent: 18.6, memoryBytes: 2_400_000_000
        ),
        ProcessGroup(
            id: .orphan, name: "孤儿进程",
            processes: [], cpuPercent: 7, memoryBytes: 30_000_000
        ),
    ]
    return VStack(spacing: 16) {
        // 项目行名字后的灰色助手芯片(agent-lineage-badge/02):只有项目组出。
        RankingCardView(
            groups: groups, metric: .cpu, cpuLeader: 51.4, memoryLeaderBytes: 5_200_000_000,
            expandedGroupIDs: [],
            agentSummary: { group in
                group.category == .project
                    ? GroupAgentSummary(counts: ["Claude Code": 67, "ZCode": 16], totalProcesses: 109)
                    : nil
            },
            onToggle: { _ in }, onEndGroup: { _ in }
        ) { _ in EmptyView() }
        RankingCardView(
            groups: groups, metric: .memory, cpuLeader: 51.4, memoryLeaderBytes: 5_200_000_000,
            expandedGroupIDs: [], density: .compact, onToggle: { _ in }, onEndGroup: { _ in }
        ) { _ in EmptyView() }
            .frame(width: 332)
        RankingCardView(
            groups: [], metric: .cpu, cpuLeader: 0, memoryLeaderBytes: 0,
            expandedGroupIDs: [], onToggle: { _ in }, onEndGroup: { _ in }
        ) { _ in EmptyView() }
    }
    .padding(24)
    .frame(width: 720)
    .background(Surface.window)
}
