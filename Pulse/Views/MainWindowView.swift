import AppKit
import PulseCore
import SwiftUI

// MARK: - 主窗口(工单 P0.5-01):全部组列表 + 三层下钻

// P0.6-05 对齐 SHOT1:药丸 tab 进标题栏工具栏、齿轮在右;内容头 = 页名大标题 +
// "芯片 · 核数 · 内存";总览 = 指标卡网格 + "此刻"环形卡 + "当前最忙"排行卡;
// CPU / 内存 tab = 指标主卡 + 排行卡(内存再加按应用环形)。

/// 主窗口场景 id:弹窗头部"在窗口中打开"按钮与第二菜单栏项都以
/// `openWindow(id:)` 打开同一窗口——两个入口,一个目的地。
enum MainWindowSceneID {
    static let value = "main"
}

/// 主窗口:展示**全部组**(排行卡读 `monitor.allGroups`),排行行 → 进程表
/// (CPU%/内存可点表头排序)→ 进程详情,三层结构与弹窗同源;数据同源实时刷新
/// (@Observable),窗口开/关不触碰弹窗可见性——采样节奏与窗口无关
/// (spec:窗口不属于"弹窗打开"状态)。
struct MainWindowView: View {
    let monitor: SystemMonitor
    /// 工具栏齿轮:设置窗(项目根目录)。
    @Environment(\.openSettings) private var openSettings
    /// 告警通知路由(工单 P1-07):消费点开通知落下的 tab(nil = 无路由场景,预览)。
    var landing: MainWindowLanding?

    /// 两窗共用呈现模型(评审 F4):卡模型 / 会话状态 / 处置请求同出处。
    @State private var model: DashboardModel
    /// 当前 tab(工单 03):药丸点击或 ←/→ 切换;初始 tab 可注入(走查预留)。
    @State private var tabSelection: MetricTabSelection
    /// 工具栏搜索框:窗口本地会话态,与 tab 选中同层;过滤纯视图层,不动数据。
    @State private var searchQuery: String = ""
    /// 清理页状态(p4-cleaner/03 + 04 + 05):按需扫描自持,不挂 MonitorFeatures;关窗即销毁
    /// (MainWindowGate),无常驻采集——稳态零增量由架构保证而非闸门。排除目录 / 扫描根
    /// 与设置页同一实例;清理历史写进采样历史的同一库;在用保护输入 = monitor 的采样
    /// 快照投影板(每轮 apply 更新,零新采集)。
    @State private var cleanerModel: CleanerModel

    /// 应用卸载器(p4-uninstaller/01):活动板同源(运行中判定输入,零新采集),
    /// 无常驻采集,进子页才收集。
    @State private var uninstallModel: UninstallModel

    /// AI 清理桥(mcp-clean/01):窗口存活期挂/摘清理页模型(仅接线,无视觉)。
    let mcpClean: McpCleanBridge?

    init(
        monitor: SystemMonitor,
        initialTab: MetricTab = .overview,
        landing: MainWindowLanding? = nil,
        cleanAssembly: CleanAssembly,
        mcpClean: McpCleanBridge? = nil
    ) {
        self.monitor = monitor
        self.landing = landing
        self.mcpClean = mcpClean
        _model = State(initialValue: DashboardModel(monitor: monitor))
        _cleanerModel = State(initialValue: cleanAssembly.makeCleanerModel())
        _uninstallModel = State(initialValue: cleanAssembly.makeUninstallModel())
        // 展示轴随电池可用性(工单 02):无内建电池的机器不含电池页。
        // 窗口新建/重建时先取路由落点(点通知时窗口可能还没开)。
        _tabSelection = State(initialValue: MetricTabSelection(
            current: landing?.pendingTab ?? initialTab,
            axis: MetricTab.displayAxis(hasBattery: monitor.features.battery.hasBattery)
        ))
    }

    var body: some View {
        @Bindable var model = model
        // 外壳必须是真容器(VStack),不能是 Group:挂在 Group 上的修饰符会复制到每个分支,
        // 进出清理页 = 整套 .toolbar 卸下重装(药丸条重建、切换动画丢失,2026-12-14 探针实证),
        // onAppear / onDisappear 也随之重跑(AI 清理桥摘了又挂)。
        return VStack(spacing: 0) {
            if tabSelection.current == .cleaner {
                // 清理页(p4-uninstaller/08 后续):列表区自己滚 + 合计条钉底,
                // 不进外层页面滚动(嵌套滚动 = 按钮跟着内容滚走,用户实报)。
                // 窗口矮时页头 shrink-0(layoutPriority):高度紧张只压缩清理页的弹性区
                // (地图最小高兜底),页头「清理」标题不再被挤得上移/晃动
                // (2026-11-09 用户实报两轮:第一轮只保了卡内标题,漏了页头)。
                VStack(alignment: .leading, spacing: 16) {
                    CleanerPageHeader(model: cleanerModel, alerts: monitor.features.alerts)
                        .layoutPriority(1)
                    cleanerBody
                }
                .padding(.horizontal, 24)
            } else {
                // 其余 tab 整页滚(卡片流),容器与弹窗同一个原生列表(main-window-native-list,
                // 2026-11-28 用户拍板「两窗一个列表组件」):只挂可见行,滚动平移已画好的行。
                // 原 ScrollView + 普通 VStack 让排行上百行全部常驻,真机滚动 ~37%。
                NativeList(rows: pageRows, resetToken: tabSelection.current, showsVerticalScroller: true)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 24)
        // 首次电池读数落地 → 电池页入轴(工单 02);被隐藏的当前 tab 回落总览。
        .onChange(of: monitor.features.battery.hasBattery) { _, hasBattery in
            tabSelection.setAxis(MetricTab.displayAxis(hasBattery: hasBattery))
        }
        // 主窗口采样闸(p2-review/05 收编):切页 = 一次 setMainWindowTab——排行
        // 模块页判据与 GPU/SMC/蓝牙/容器家族闸全由 tab 槽在 monitor 侧派生
        // (`MonitorVisibility` 派生读数)。关窗归 MainWindowGate 写 nil。
        .onChange(of: tabSelection.current) { _, newTab in
            monitor.setMainWindowTab(newTab)
        }
        // 点开告警通知 / 弹窗「查看全部」→ 直达对应 tab(工单 P1-07;排行卡落地即展开,
        // ranking-limit/01):窗口存活时响应广播并清掉路由落点(发起方可能已记,留着会在
        // 下次冷开窗重放);窗口刚被 openWindow 拉起时 onAppear 消费落点。
        .onReceive(NotificationCenter.default.publisher(
            for: MainWindowLanding.openMainWindowNotification
        )) { notification in
            if let raw = notification.userInfo?[MainWindowLanding.tabUserInfoKey] as? String,
               let tab = MetricTab(rawValue: raw) {
                tabSelection.current = tab
            }
            if let rankingID = notification.userInfo?[MainWindowLanding.rankingUserInfoKey] as? String {
                model.expandRanking(rankingID)
            }
            if let focus = notification.userInfo.flatMap(MainWindowLanding.focus(from:)) {
                // 历史定位(alert-spike-route/02):转交历史模块,历史页出现时消费。
                monitor.features.history.submitFocusRequest(focus)
            }
            landing?.clearPending()
        }
        .onAppear {
            if let tab = landing?.consumePendingTab() {
                tabSelection.current = tab
            }
            if let rankingID = landing?.consumePendingRankingID() {
                model.expandRanking(rankingID)
            }
            if let focus = landing?.consumePendingFocus() {
                // 冷开窗:落点随窗口出现消费,定位请求同拍转交历史模块
                // (alert-spike-route/02)。
                monitor.features.history.submitFocusRequest(focus)
            }
            // AI 清理桥挂接(mcp-clean/01):清理页模型归窗口存活期,关窗即摘。
            mcpClean?.attachWindowModel(cleanerModel)
            // 进场即报当前 tab:覆盖深链落点(onChange 只管后续切换;引导值由
            // MainWindowGate.onAppear 先写,此处同值 no-op)。
            monitor.setMainWindowTab(tabSelection.current)
            MainWindowPlacement.repositionIfOffscreen()
            // 系统窗口恢复套旧 frame 发生在 onAppear 之后——补一拍延迟守卫。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                MainWindowPlacement.repositionIfOffscreen()
            }
        }
        .onDisappear {
            mcpClean?.detachWindowModel()
        }
        // 外接屏断电后系统把窗口还回幻影屏坐标(AX/截屏/人眼都够不着),
        // 应用重新激活时再守一次——"打开主窗口像没反应"的根因之一。
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification
        )) { _ in
            MainWindowPlacement.repositionIfOffscreen()
        }
        // 谁在运行变了(应用启动 / 退出)→ 清理清单重读。清单里「所属应用在运行就不出现」
        // 的条目是读清单时现查的,这里不查,只让清理页重读;窗口关着时本视图不在,零动作。
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didLaunchApplicationNotification
        )) { _ in
            cleanerModel.noteRunningAppsMayHaveChanged()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(
            for: NSWorkspace.didTerminateApplicationNotification
        )) { _ in
            cleanerModel.noteRunningAppsMayHaveChanged()
        }
        // spec 最小尺寸 ~720×560;弹窗的宽度约束是 MenuBarExtra 专用,此处不适用。
        .frame(minWidth: 720, minHeight: 560)
        .containerBackground(Surface.window, for: .window)
        .toolbar {
            // 工具栏按 720 最小窗宽做预算(全局原则,见 DESIGN.md §Layout 与
            // §Do's and Don'ts):药丸 tab、搜索框、齿轮之外再加项,先验证 720 宽下不触发
            // >> 溢出菜单。药丸条装得下靠「只选中项带文字」,见 MetricPillTabBar。
            ToolbarItem(placement: .principal) {
                MetricPillTabBar(selection: $tabSelection)
            }
            ToolbarItem(placement: .primaryAction) {
                MainSearchField(query: $searchQuery)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("设置项目根目录")
                .accessibilityLabel("设置")
            }
        }
        // 工具栏不展示窗口标题(Window 场景名"Pulse")——标题文字占掉左侧一截,
        // 是 720 最小窗宽下工具栏溢出(搜索框被收进 >> 菜单)的推手之一;
        // NSWindow.title 仍是 Pulse,离屏守卫按标题找窗口不受影响。
        .toolbar(removing: .title)
        .modifier(KillFailureAlert(report: $model.killFailureReport))
    }

    /// 当前 tab 的展示内容(纯逻辑折叠,与弹窗同一出处):榜单序、组行口径、内存分段。
    private var content: MetricTabContent {
        model.content(tab: tabSelection.current)
    }

    /// 搜索过滤器(视图直接持有的归一口径;空查询时全部旁路)。
    private var searchFilter: ProcessSearchFilter {
        ProcessSearchFilter(query: searchQuery)
    }

    /// 搜索生效时的可见组(口径在 ProcessSearchFilter.filteredGroups)。
    private var displayGroups: [ProcessGroup] {
        ProcessSearchFilter.filteredGroups(content.ranking, filter: searchFilter) { group in
            monitor.drilldown.map { $0.rows(for: group) }
        }
    }

    /// 页头 + tab 内容的原生列表行。内容头(SHOT1:`Overview` 大标题 + `Apple M1 Max ·
    /// 10 cores · 64 GB`)是统一组件 `PageHeader` 全尺寸档(popover-header/01),本机一行
    /// **只有总览带**(用户拍板 2026-11-02,判据在 PageHeader 单点);触发中告警走页头右侧
    /// 小条(AlertHeaderIndicator,2026-11-16 用户实报「横幅在页头下方把内容推下移」)。
    /// 页头随内容一起滚(同原整页滚)。页头 → 首卡 16 = 页头底 8 + 首卡上半间距 8。
    private var pageRows: [NativeListRow] {
        let tab = tabSelection.current
        let alerts = monitor.features.alerts
        let header = NativeListRow(kind: "page-header", height: .measured(key: "page-header-\(tab)")) {
            AnyView(
                PageHeader(tab: tab, style: .full) {
                    AlertHeaderIndicator(center: alerts)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            )
        }
        return [header] + tabRows
    }

    /// tab 内容:卡片序列与弹窗同一份(MetricTabStack.blocks),拼行同一份
    /// (MetricTabNativeRows);主窗口用全尺寸档、卡间距 16、页边 24,组排行带搜索过滤、
    /// 原地展开截断与可排序进程表。
    /// 截断(ranking-limit/01,与弹窗同规则):只列前 20,末行「显示全部」原地展开;
    /// 搜索命中不截——过滤本身已经收窄。meter 归一榜首仍取全榜单(content 口径),
    /// 过滤不改变条的相对读数。
    private var tabRows: [NativeListRow] {
        let tab = tabSelection.current
        let stack = MetricTabStack(
            tab: tab,
            isCompact: false,
            monitor: monitor,
            model: model,
            cleanerModel: cleanerModel,
            content: content,
            onSelectTab: { tabSelection.current = $0 },
            overflowPolicy: .expandInPlace
        ) { EmptyView() }
        let filter = searchFilter
        let content = content
        let model = model
        let drilldown = monitor.drilldown
        return MetricTabNativeRows(
            blocks: stack.blocks,
            isCompact: false,
            groupRanking: GroupRankingRowsSpec(
                groups: filter.isActive ? displayGroups : content.ranking,
                metric: content.metric,
                cpuLeader: content.cpuLeader,
                memoryLeaderBytes: content.memoryLeaderBytes,
                expandedGroupIDs: model.expandedGroupIDs,
                emptyMessage: filter.isActive
                    ? RankingEmptyMessage(
                        title: "没有匹配“\(filter.normalized)”的结果",
                        detail: "试试应用名的片段,或输入纯数字按 PID 前缀搜"
                    )
                    : RankingEmptyMessage(title: "暂无活动组", detail: "首轮采样尚未完成,或系统极端空闲"),
                overflow: filter.isActive
                    ? nil
                    : RankingOverflowPolicy.expandInPlace.action(
                        for: MetricTabBlockBuilder.groupRankingID(for: tab), model: model
                    ),
                onToggle: model.toggleExpansion(of:),
                onEndGroup: model.requestEndGroup,
                expandedContent: { group in
                    AnyView(Group {
                        if let drilldown {
                            SortableProcessTableView(
                                group: group,
                                drilldown: drilldown,
                                searchFilter: filter,
                                selectedProcessID: Binding(
                                    get: { model.selectedProcessID },
                                    set: { model.selectedProcessID = $0 }
                                ),
                                onEndProcess: model.requestEndProcess
                            )
                            // 展开的组共用一种复用行:按组定身份,排序等表内 @State 不串到
                            // 别的组(评审 MEDIUM)。
                            .id(group.id)
                        }
                    })
                },
                agentSummary: { group in drilldown?.agentSummary(for: group) }
            ),
            moduleOverflow: { RankingOverflowPolicy.expandInPlace.action(for: $0, model: model) },
            halfGap: 8,
            horizontalInset: 24,
            trimsTrailingGap: true
        ).rows
    }

    /// 清理页(p4-cleaner/03):整页自持(按需扫描,无 MonitorFeatures 卡片栈),不进
    /// MetricTabStack;弹窗侧不会走到(popoverAxis 已排除)。页头 `CleanerPageHeader`
    /// (标题 + 扫描状态 + 扫描按钮)在同一槽位画,`CleanerTabView` 不再自画标题。
    private var cleanerBody: some View {
        @Bindable var model = model
        return CleanerTabView(
            model: cleanerModel,
            uninstallModel: uninstallModel,
            pendingCrossPageJunkGroup: $model.pendingCleanerJunkGroup
        )
        // flex:1(用户拍板 2026-11-05):title 顶格,content 吃满剩余——
        // 沿链路逐层传 .infinity,任何一层断了整列回退「按内容自适应」。
        .frame(maxHeight: .infinity)
    }
}

// MARK: - 工具栏搜索框

/// 主窗口工具栏搜索框:放大镜 + 无边框输入 + 一键清空。⌘F 聚焦;
/// Esc 先清空、再按一次失焦。药丸 tab 占了 principal,搜索框与齿轮同为
/// primaryAction(声明序在前 → 摆齿轮左侧);宽度定长,药丸 tab 在 720
/// 最小窗宽下不挤。⌘F / Esc 行为属手动验收。
/// 不用系统 `.searchable(placement: .toolbar)`(2026-11-24 实测,用户拍板留自绘):
/// macOS 窗口工具栏里系统搜索框自占一块玻璃底、固定排最右,`DefaultToolbarItem(kind: .search)`
/// 在 Mac 上只支持底栏,指定 primaryAction 被忽略——做不到「输入框 + 齿轮同组、齿轮在右」。
private struct MainSearchField: View {
    @Binding var query: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: IconSize.inline))
                .foregroundStyle(.secondary)
            TextField("搜索应用或 PID", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                // 定宽 132 内让输入框先让位:理想宽超预算时整行溢出,frame 居中裁掉
                // 两侧内距(左内距消失的成因)。可缩到 0 + 单行尾截,占位/内容显示「…」。
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 0, maxWidth: .infinity)
                .focused($isFocused)
                .keyboardShortcut("f", modifiers: .command)
                .onExitCommand {
                    if query.isEmpty {
                        isFocused = false
                    } else {
                        query = ""
                    }
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: IconSize.inline))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空搜索")
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: .capsule)
        // 定长是 720 窗宽预算的一部分:宁可搜索框窄,不要工具栏溢出菜单。
        // 系统玻璃组底把本项与齿轮包在一起,却不给自定义视图左内距——胶囊会贴组底
        // 左缘。左侧自留 {spacing.inline} 6(与组底上下留白同量,同心),从 132 预算里扣。
        .frame(width: 126)
        .padding(.leading, 6)
    }
}

// MARK: - 主窗口进程表(表头可排序)

/// 主窗口进程表:组卡展开后的表区。表头 CPU%/内存两列可点排序
/// (排序纯逻辑在 `ProcessTableOrder`,单测见 MainWindowModelTests;
/// 表头指示符渲染与点按属手动验收);进程行与进程详情直接复用弹窗的
/// `ProcessRowView` / `ProcessDetailView`——同一批组件,窗口版只多了排序。
struct SortableProcessTableView: View {
    let group: ProcessGroup
    let drilldown: DrilldownState
    /// 工具栏搜索:组名命中 → 全部行,否则只留命中行(口径在 ProcessSearchFilter)。
    let searchFilter: ProcessSearchFilter
    /// 当前展开详情的进程(nil = 全部收起),跨组唯一由主窗口持有。
    @Binding var selectedProcessID: pid_t?
    @State private var order = ProcessTableOrder()
    /// 处置请求上抛:请求 ≠ 执行,确认对话框把关后才发信号(与弹窗同关卡)。
    let onEndProcess: (KillTarget) -> Void

    var body: some View {
        // rows(for:) 保持引擎既定序(进程 CPU% 降序)——搜索过滤保序叠加其上,
        // 排序再叠加过滤结果:同值次键 pid 升序,排序跨采样轮稳定,进窗口默认
        // 观感与弹窗一致。
        let rows = order.sorted(searchFilter.filterRows(for: group, in: drilldown.rows(for: group)))
        // 进程行 meter 榜首(工单 P0.6-02):当前表内 CPU% 最大者——
        // 无论按哪列排序,meter 恒以 CPU 占比取值(CPU 指标驱动 meter),
        // 换列排序只换行序,不换条的口径。
        let cpuLeader = Leaderboard.leader(rows, by: \.cpuPercent)
        VStack(spacing: 0) {
            tableHeader
            // 普通堆叠:本表装在原生列表的自量行里,惰性容器在「高度无上限」的量法下
            // 报不准(DESIGN.md 排行列表条;弹窗下钻同理)。
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    ProcessRowView(
                        row: row,
                        isSelected: selectedProcessID == row.pid,
                        meterFraction: MeterNormalization.fraction(row.cpuPercent, leader: cpuLeader)
                    ) {
                        selectedProcessID = selectedProcessID == row.pid ? nil : row.pid
                    }
                    if selectedProcessID == row.pid, let detail = drilldown.detail(for: row.pid) {
                        ProcessDetailView(detail: detail, onEnd: onEndProcess)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 10))
    }

    /// 排序表头:列布局与 ProcessRowView 对齐(名/pid 在前,CPU%/内存尾部对齐),
    /// 只有 CPU% 与内存两列可点;活跃列带小箭头(降序▾ / 升序▴),非活跃列无箭头。
    private var tableHeader: some View {
        HStack(spacing: 8) {
            Text("进程")
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            headerButton(title: "CPU%", key: .cpu, minWidth: 44)
            headerButton(title: "内存", key: .memory, minWidth: 56)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    /// 单个可点表头:点同列 = 升降切换;换列 = 该列降序(主视角)。
    /// minWidth 与 ProcessRowView 的数值列一致,尾部对齐不跑偏。
    private func headerButton(
        title: String,
        key: ProcessTableSortKey,
        minWidth: CGFloat
    ) -> some View {
        Button {
            order.toggle(key)
        } label: {
            HStack(spacing: 2) {
                if order.key == key {
                    Image(systemName: order.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: IconSize.chevron, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: minWidth, alignment: .trailing)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("按\(title)排序")
        .accessibilityLabel("按\(title)排序")
        .accessibilityValue(order.key == key ? (order.ascending ? "升序" : "降序") : "未启用")
    }
}

// MARK: - 预览(Synthetic 源,spec 测试决策:UI 以预览 + 手动下钻验收)

// 预览树:7 个 App 组 + 1 个系统组 = 8 组,弹窗只显示 Top-5,
// 主窗口全显示——预览即"超出 Top-5 仍可见"的验收锚点。
#Preview("主窗口:全部 8 组(弹窗只装下 5 组)") {
    let now = Date()
    let apps = (1 ... 7).map { index in
        RawProcess(
            pid: pid_t(200 + index),
            parentPID: 1,
            executablePath: "/Applications/A\(index * 10).app/Contents/MacOS/A\(index * 10)",
            cpuTimeNanoseconds: UInt64(index) * 300_000_000,
            physicalFootprintBytes: UInt64(index) * 40_000_000
        )
    }
    let windowServer = RawProcess(
        pid: 1,
        parentPID: 0,
        executablePath: "/System/Library/CoreServices/WindowServer.app/Contents/MacOS/WindowServer"
    )
    let monitor = SystemMonitor.preview(
        source: SyntheticProcessSource(snapshots: [
            ProcessSnapshot(takenAt: now, processes: apps + [windowServer]),
            ProcessSnapshot(
                takenAt: now.addingTimeInterval(5),
                // 差分出互不相同的 CPU%(A70 最高,榜单降序一目了然)。
                processes: apps.map { process in
                    RawProcess(
                        pid: process.pid,
                        parentPID: process.parentPID,
                        executablePath: process.executablePath,
                        cpuTimeNanoseconds: process.cpuTimeNanoseconds
                            + UInt64(process.pid - 200) * 100_000_000,
                        physicalFootprintBytes: process.physicalFootprintBytes
                    )
                } + [windowServer]
            ),
        ])
    )
    return MainWindowView(monitor: monitor, cleanAssembly: .preview(monitor: monitor))
        .task { monitor.start() }
}
