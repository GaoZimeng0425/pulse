import PulseCore
import SwiftUI

// MARK: - 会话子页两卡(agent-tab/08)

//
// 子页骨架:三家各一张卡(Claude Code / ZCode / OpenCode),卡头右侧计数,卡身每个会话
// 一块 lift 小块。块分左右两半:
// · 左 = 这是谁、在干什么:图标 + 项目名(后接 worktree / 分支 / 未提交 / 状态 chip)
//   → 摘要 → 路径 → 元信息;
// · 右 = 带标签的读数块(`AgentSessionMetric`:标签 → 读数 → meter → 注脚)。
// 读数一律自带口径与单位,不出裸数字——单摆一个「23%」「6/10」,读者看不出是什么。

/// 会话块右侧读数块:标签(micro tertiary)+ 读数(值 semibold)→ meter → 注脚。
private struct AgentSessionMetric: View {
    let label: String
    let value: String
    /// nil = 不画 meter(读数缺失时)。
    let fraction: Double?
    let caption: String?
    let compact: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                Text(value)
                    .font(.system(size: RowMetrics.valueFontSize(compact: compact), weight: .semibold))
                    .monospacedDigit()
            }
            if let fraction {
                MeterBar(fraction: fraction, tint: agentsAccent)
                    .frame(width: RowMetrics.meterWidth(compact: compact))
            }
            if let caption {
                Text(caption)
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .fixedSize()
    }
}

/// 会话 lift 小块:左图标 + 文字列,右读数块。标题恒为项目名——工作目录先经
/// PulseCore `AgentSessionLocation` 折回主仓;不折的话,worktree 里的会话只顶着
/// 工作目录的末段名,看不出属于哪个项目。worktree 名另挂带分支图标的 chip,路径行
/// 给缩写后的工作目录。分支与「未提交」chip 吃 `gitStatuses` 查表(PulseCore
/// `SessionGitStatus`):非 git 仓库安静缺位,不占位。
private struct AgentSessionTile<Badge: View, Metric: View>: View {
    let systemImage: String
    let tint: Color
    let name: String
    var worktree: String?
    var branch: String?
    var dirty = false
    let summary: String?
    var path: String?
    let meta: String?
    let compact: Bool
    @ViewBuilder var badge: () -> Badge
    @ViewBuilder var metric: () -> Metric

    var body: some View {
        HStack(alignment: .top, spacing: RowMetrics.spacing(compact: compact)) {
            Image(systemName: systemImage)
                .font(.system(size: IconSize.leading(compact: compact), weight: .medium))
                .foregroundStyle(tint)
                .frame(width: RowMetrics.iconSize(compact: compact))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: RowMetrics.nameFontSize(compact: compact), weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let worktree {
                        ChipView(
                            text: worktree,
                            tint: Surface.inkTertiary,
                            profile: .inline,
                            systemImage: "arrow.triangle.branch",
                            help: "在 worktree「\(worktree)」里运行"
                        )
                    }
                    if let branch {
                        ChipView(
                            text: branch,
                            tint: Surface.inkTertiary,
                            profile: .inline,
                            help: "会话工作目录的当前 git 分支"
                        )
                    }
                    if dirty {
                        ChipView(
                            text: "未提交",
                            tint: Surface.warning,
                            profile: .inline,
                            help: "工作区有未提交改动(含未跟踪文件)"
                        )
                    }
                    badge()
                }
                if let summary {
                    Text(summary)
                        .font(.system(size: RowMetrics.subFontSize(compact: compact)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let path {
                    Label {
                        Text(path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "folder")
                            .font(.system(size: IconSize.inline))
                    }
                    .labelStyle(AgentSessionPathLabelStyle())
                    .help(path)
                }
                if let meta {
                    Text(meta)
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            metric()
        }
        .padding(compact ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.cardHigh, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// 路径行:folder 图标 + 路径(micro tertiary,图标-文字 4)。
private struct AgentSessionPathLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.tertiary)
    }
}

/// 工作目录 → 位置(home 缩写 `~`;解析失败 nil,调用方退回旧名)。
private func agentSessionLocation(_ path: String?) -> AgentSessionLocation? {
    guard let path, !path.isEmpty else { return nil }
    return AgentSessionLocation.resolve(path: path, home: NSHomeDirectory())
}

/// 卡头右侧计数:「2 个实例」。
private struct AgentSessionCount: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}

// MARK: - Claude Code

/// Claude Code 会话卡:一实例一块——名 + 状态 / 任务摘要 / 模型·运行时长·子代理·pid;
/// 右「上下文 N%」+ meter + 「已用 / 窗口上限」。上下文口径:末条请求
/// input+cache_read(首建缓存期 input+creation)÷ 窗口上限(200k/1M 二档,abtop 同款)。
struct ClaudeSessionsCardView: View {
    let sessions: [ClaudeAgentSessionStatus]
    /// 工作目录 → git 状态(agent-git-status/01);缺省空表(非 Live 装配)。
    var gitStatuses: [String: SessionGitStatus] = [:]
    /// 弹窗紧凑档。
    var isCompact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(symbolName: "ant", title: "Claude Code", tint: agentsAccent) {
                if !sessions.isEmpty {
                    AgentSessionCount(text: "\(sessions.count) 个实例")
                }
            }
            if sessions.isEmpty {
                CardEmptyState(
                    title: "没有在跑的 Claude Code",
                    detail: "实例启动后,这里列出项目、当前任务与上下文占用"
                )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sessions) { session in
                        tile(session)
                    }
                }
            }
        }
        .cardShell(compact: isCompact)
    }

    private func tile(_ session: ClaudeAgentSessionStatus) -> some View {
        let location = agentSessionLocation(session.cwd)
        let git = gitStatuses[session.cwd]
        return AgentSessionTile(
            systemImage: "ant",
            tint: agentsAccent,
            name: location?.project ?? session.projectName,
            worktree: location?.worktree,
            branch: git?.branch,
            dirty: git?.dirty ?? false,
            summary: session.taskSummary,
            path: location?.displayPath,
            meta: meta(session, location: location),
            compact: isCompact
        ) {
            if let label = session.statusLabel {
                ChipView(
                    text: label,
                    tint: session.status?.lowercased() == "busy" ? agentsAccent : Surface.inkTertiary,
                    profile: .inline
                )
            }
        } metric: {
            AgentSessionMetric(
                label: "上下文",
                value: session.contextFraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                fraction: session.contextFraction,
                caption: contextCaption(session),
                compact: isCompact
            )
            .help("当前会话已占用的上下文窗口(末条请求的输入 + 缓存读 ÷ 窗口上限)")
        }
    }

    /// 元信息:会话名(与项目 / worktree 不同才写)· 模型 · 运行时长 · 子代理 N ·
    /// pid(缺失项省略,不占位)。
    private func meta(_ session: ClaudeAgentSessionStatus, location: AgentSessionLocation?) -> String {
        var parts: [String] = []
        if let name = session.name, name != location?.project, name != location?.worktree {
            parts.append("会话「\(name)」")
        }
        if let model = session.model {
            parts.append(AgentUsageWindow.modelDisplayName(model))
        }
        if let ageSeconds = session.ageSeconds {
            parts.append("运行 \(PulseFormat.duration(seconds: ageSeconds))")
        }
        if session.subagentCount > 0 {
            parts.append("子代理 \(session.subagentCount)")
        }
        parts.append("pid \(session.pid)")
        return parts.joined(separator: " · ")
    }

    /// 注脚「480k / 1M」;读数缺失(新会话未发首条)如实说明。
    private func contextCaption(_ session: ClaudeAgentSessionStatus) -> String {
        guard let used = session.contextTokens, let limit = session.contextLimit else {
            return "尚无请求"
        }
        // 窗口上限是整档(200k / 1M),去掉「1.0M」的尾零。
        let limitText = agentTokenText(limit).replacingOccurrences(of: ".0", with: "")
        return "\(agentTokenText(used)) / \(limitText)"
    }
}

// MARK: - ZCode

/// ZCode 会话卡:一会话一块——工作区 + 在跑/空闲 / 更新于 N 前 · 会话短 id;
/// 右「子代理 在跑 / 总数」+ meter + 「累计 N tokens」。只看近一天有更新的会话;
/// 在跑 = 状态非终态(completed 等)。
struct ZCodeSessionsCardView: View {
    let sessions: [ZCodeSessionStatus]
    /// 工作区路径 → git 状态(agent-git-status/01);缺省空表(非 Live 装配)。
    var gitStatuses: [String: SessionGitStatus] = [:]
    /// 弹窗紧凑档。
    var isCompact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(symbolName: "chevron.left.forwardslash.chevron.right", title: "ZCode", tint: agentsAccent) {
                if !sessions.isEmpty {
                    AgentSessionCount(text: "近一天 \(sessions.count) 个会话")
                }
            }
            if sessions.isEmpty {
                CardEmptyState(
                    title: "ZCode 近一天没有会话",
                    detail: "子代理开始干活时,这里列出工作区与运行状态"
                )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sessions) { session in
                        tile(session)
                    }
                }
            }
        }
        .cardShell(compact: isCompact)
    }

    private func tile(_ session: ZCodeSessionStatus) -> some View {
        let running = session.activeAgents > 0
        let location = agentSessionLocation(session.workspaceRoot)
        let git = session.workspaceRoot.flatMap { gitStatuses[$0] }
        return AgentSessionTile(
            systemImage: "chevron.left.forwardslash.chevron.right",
            tint: running ? agentsAccent : Surface.inactive,
            name: location?.project ?? session.workspaceName ?? shortSessionID(session.sessionId),
            worktree: location?.worktree,
            branch: git?.branch,
            dirty: git?.dirty ?? false,
            summary: session.updatedAgoSeconds.map { "更新于 \(PulseFormat.duration(seconds: $0))前" },
            path: location?.displayPath,
            meta: "会话 \(shortSessionID(session.sessionId))",
            compact: isCompact
        ) {
            ChipView(
                text: running ? "在跑" : "空闲",
                tint: running ? agentsAccent : Surface.inkTertiary,
                profile: .inline
            )
        } metric: {
            AgentSessionMetric(
                label: "子代理在跑",
                value: "\(session.activeAgents) / \(session.totalAgents)",
                fraction: session.totalAgents > 0
                    ? Double(session.activeAgents) / Double(session.totalAgents)
                    : nil,
                caption: session.totalTokens.map { "累计 \(agentTokenText($0)) tokens" },
                compact: isCompact
            )
            .help("在跑的子代理数 / 本会话全部子代理数;注脚为本会话全部子代理的 token 合计")
        }
    }

    /// "sess_<uuid>" → 前 8 位。
    private func shortSessionID(_ sessionId: String) -> String {
        String(sessionId.dropFirst("sess_".count).prefix(8))
    }
}

// MARK: - OpenCode(agent-opencode/01)

/// OpenCode 会话卡:一个在跑的客户端实例一块——项目 + 启动形态 / 会话标题 /
/// agent · 模型 · 运行时长 · 子会话 · pid;右「Token <合计>」+「输入 X · 输出 Y」。
/// 实例是 TUI / run / mini / acp 的客户端进程(后台服务 `serve` 不算,它不持有界面
/// 会话)。忙闲不可知(会话库的状态列实测为空),名称后的芯片写客观的启动形态,
/// 不写「在跑 / 空闲」。
struct OpenCodeSessionsCardView: View {
    let sessions: [OpenCodeAgentSessionStatus]
    /// 工作目录 → git 状态(agent-git-status/01);缺省空表(非 Live 装配)。
    var gitStatuses: [String: SessionGitStatus] = [:]
    /// 弹窗紧凑档。
    var isCompact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(symbolName: "curlybraces", title: "OpenCode", tint: agentsAccent) {
                if !sessions.isEmpty {
                    AgentSessionCount(text: "\(sessions.count) 个实例")
                }
            }
            if sessions.isEmpty {
                CardEmptyState(
                    title: "没有在跑的 OpenCode",
                    detail: "opencode 启动后,这里列出项目、当前模型与 token 用量"
                )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sessions) { session in
                        tile(session)
                    }
                }
            }
        }
        .cardShell(compact: isCompact)
    }

    private func tile(_ session: OpenCodeAgentSessionStatus) -> some View {
        let location = agentSessionLocation(session.cwd)
        let git = gitStatuses[session.cwd]
        return AgentSessionTile(
            systemImage: "curlybraces",
            tint: agentsAccent,
            name: location?.project ?? session.projectName,
            worktree: location?.worktree,
            branch: git?.branch,
            dirty: git?.dirty ?? false,
            summary: session.title,
            path: location?.displayPath,
            meta: meta(session),
            compact: isCompact
        ) {
            ChipView(
                text: session.mode.label,
                tint: Surface.inkTertiary,
                profile: .inline,
                help: modeHelp(session.mode)
            )
        } metric: {
            AgentSessionMetric(
                label: "Token",
                value: session.tokens.map { agentTokenText($0.total) } ?? "—",
                fraction: nil,
                caption: session.tokenCaption,
                compact: isCompact
            )
            .help("该会话自身的 token 用量(不含子会话):数值为合计,注脚分输入与输出")
        }
    }

    /// 元信息:agent 名 · 模型 · 运行时长 · 子会话 N · pid(缺失项省略,不占位)。
    private func meta(_ session: OpenCodeAgentSessionStatus) -> String {
        var parts: [String] = []
        if let agent = session.agentName {
            parts.append(agent)
        }
        if let model = session.model {
            parts.append(model.displayName)
        }
        if let ageSeconds = session.ageSeconds {
            parts.append("运行 \(PulseFormat.duration(seconds: ageSeconds))")
        }
        if session.childSessionCount > 0 {
            parts.append("子会话 \(session.childSessionCount)")
        }
        parts.append("pid \(session.pid)")
        return parts.joined(separator: " · ")
    }

    private func modeHelp(_ mode: OpenCodeInstance.LaunchMode) -> String {
        switch mode {
        case .tui: "启动形态:终端界面"
        case .run: "启动形态:一次性提交(opencode run),任务结束进程即退出"
        case .mini: "启动形态:极简界面"
        case .acp: "启动形态:编辑器的 Agent Client Protocol 服务端"
        }
    }
}

#Preview("会话子页") {
    let claudeSessions = [
        ClaudeAgentSessionStatus(
            pid: 65825, sessionId: "b175530f", projectName: "octok-client",
            cwd: "/Users/x/octok-client", status: "busy", ageSeconds: 13540,
            model: "claude-opus-5-5", contextTokens: 480_499, contextLimit: 1_000_000,
            subagentCount: 3
        ),
        ClaudeAgentSessionStatus(
            pid: 21510, sessionId: "8f0d21aa", projectName: "pulse",
            cwd: "/Users/x/pulse", status: "idle", ageSeconds: 7200,
            model: nil, contextTokens: nil, contextLimit: nil, subagentCount: 0
        ),
    ]
    let zcodeSessions = [
        ZCodeSessionStatus(
            sessionId: "sess_3667bf67", workspaceName: "pulse", activeAgents: 6,
            totalAgents: 10, totalTokens: 6_900_000, updatedAgoSeconds: 42
        ),
        ZCodeSessionStatus(
            sessionId: "sess_717b5fec", workspaceName: "octok-client", activeAgents: 0,
            totalAgents: 2, totalTokens: nil, updatedAgoSeconds: 3600
        ),
    ]
    let opencodeSessions = [
        OpenCodeAgentSessionStatus(
            pid: 48210, projectName: "pulse", cwd: "/Users/x/pulse", mode: .tui,
            title: "接入 OpenCode 会话卡", agentName: "build",
            model: OpenCodeModelResolver.Resolution(
                model: OpenCodeModelRef(providerID: "zhipuai-coding-plan", modelID: "glm-5.3", variant: "max"),
                source: .session
            ),
            ageSeconds: 13540, tokens: OpenCodeTokenCounts(
                input: 1_500_000,
                output: 2000,
                reasoning: 300,
                cacheRead: 900_000,
                cacheWrite: 40000
            ),
            childSessionCount: 2
        ),
        OpenCodeAgentSessionStatus(
            pid: 49314, projectName: "nemo", cwd: "/Users/x/nemo", mode: .run,
            title: nil, agentName: nil, model: nil, ageSeconds: 6, tokens: nil, childSessionCount: 0
        ),
    ]
    return VStack(spacing: 16) {
        ClaudeSessionsCardView(
            sessions: claudeSessions,
            gitStatuses: [
                "/Users/x/octok-client": SessionGitStatus(branch: "feat/payment", dirty: true),
                "/Users/x/pulse": SessionGitStatus(branch: "develop", dirty: false),
            ]
        )
        ZCodeSessionsCardView(
            sessions: zcodeSessions,
            gitStatuses: ["/Users/x/pulse": SessionGitStatus(branch: "develop", dirty: false)]
        )
        OpenCodeSessionsCardView(
            sessions: opencodeSessions,
            gitStatuses: ["/Users/x/pulse": SessionGitStatus(branch: "develop", dirty: false)]
        )
    }
    .padding(24)
    .frame(width: 680)
    .background(Surface.window)
}
