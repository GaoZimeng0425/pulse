# 03: 助手叫法统一成「Claude Code」

**What to build:** 改之前:项目行芯片、进程行芯片、能耗卡、会话卡已经写「Claude Code」(01 / 02 票面的
跟进),但同一个助手在别处还写「Claude」——消耗页的图例、走势图悬停浮层、图表脚注、两种空态说明、
「重新扫描」悬停说明、数字卡「Claude 用量」,项目榜单明细的「来源」图例,设置页 MCP 说明,清理项
「CodexBar 用量历史」的说明,AI 查询工具自查文本里的会话行。改之后:凡是指 Claude Code 的可见文字
一律写「Claude Code」。Claude 桌面 App 的条目(缓存清理项「Claude 桌面版缓存」等)与识别表里桌面 App
的 Helper 仍写「Claude」,不动。

**Blocked by:** None (can start immediately).

**Status:** done(2026-12-28,develop@08e7de3;Release 已由合并后钩子装机,agent 实机目验,用户目验归用户。
立票即分诊:2026-12-28 用户看完 02 的汇报后指示「统一 Claude Code」。冗余搜查:`.scratch` 里提到
「Claude Code」的票都在讲别的(清理规则、缓存目录移植、会话卡、助手芯片),没有以叫法统一为题的票;
`.out-of-scope/` 两条均无关。分类 enhancement。)

## Agent Brief

**Category:** enhancement

**Summary:** 界面与 AI 查询工具输出里指 Claude Code 的文字统一叫「Claude Code」;类型名与代码注释里
对数据源的叫法不动。

**Current behavior:**

会话卡卡头与三处助手芯片写「Claude Code」(2026-12-26 起);其余可见文字仍写「Claude」,同一个
助手在 app 里有两个叫法,用户按「Claude Code」去找会找不到。

**Desired behavior:**

- 消耗页:图例、图表脚注「… 合计」、两种空态说明、「重新扫描」悬停说明、数字卡标题
  「Claude Code 用量」。
- 走势图悬停浮层的分项名、图表序列名;项目榜单明细的「来源」图例。
- 设置页「AI 助手查询(MCP)」说明;清理项「CodexBar 用量历史」的说明。
- AI 查询工具自查文本「当前会话(<助手名> <短号> …)」。
- `GLOSSARY.md`「账本」「来源」两条同步。
- **不改**:类型名(`ClaudeUsageSnapshot` 等)、内部注释里的数据源叫法(「Claude 增量读」等)、
  Claude 桌面 App 的条目、ZCode / OpenCode 的叫法、图例配色。

**Key interfaces:**

- 无新接口。`AgentUsageInsightQuery.SessionUsage.harness` 的取值由 `"Claude"` 变 `"Claude Code"`
  (只用于显示,没有代码按字面量比较它)。

**Acceptance criteria:**

- [x] 消耗页:图例、图表脚注、两种空态说明、「重新扫描」悬停说明、数字卡标题都写「Claude Code」
- [x] 走势图悬停浮层分项名、项目榜单明细「来源」图例写「Claude Code」
- [x] 设置页 MCP 说明、CodexBar 用量历史的说明写「Claude Code」
- [x] 自查文本的会话行写「Claude Code」;`GLOSSARY.md` 两条同步
- [x] Claude 桌面 App 相关条目没有被误改(缓存清理项、识别表 Helper)
- [x] `xcodegen generate` → `sh scripts/check.sh` 全绿(报告引用脚本退出码与日志路径)
- [ ] 用户目验:消耗页与项目榜单明细、设置页里找「Claude」,只剩「Claude Code」

**Out of scope:**

- 类型名 / 内部注释的改名
- 用量页图例配色与布局

## Comments

- 2026-12-28 实施完成(分支 `feat/agent-lineage-badge`)。只改字符串与紧挨着它的说明注释,共 9 个文件
  22 行:消耗页视图、数字卡、图表、项目榜单、设置页、缓存目录表(核心包)、AI 查询工具入口、
  `AgentUsageInsight` 注释、`GLOSSARY.md`。没有任何测试断言这些可见文字;门禁见下一条。
  这是本克隆装上 git 闸门(2026-12-28)后的第一次提交:提交前 lint 与构建门禁、合并后自动装机
  都由钩子执行。
  门禁:`xcodegen generate` 后 `sh scripts/check.sh` 退出码 0(耗时 159s;lint + 自测 51 + 核心包 1220 +
  app 558 = 1778 例,0 失败;日志 `<worktree>/build/gate-170954.log`)。Mimosa 完整审计:0 findings
  (仅静态、调用图部分覆盖,不作安全结论)。
- 2026-12-28 提交 d7b75dd 经 pre-commit 门禁(lint、增量构建、PulseCore 测试编译,11s);合入
  develop@08e7de3(合并后的代码树与过门禁的分支顶端一致)。**合并后钩子第一次自动跑完**:回收(无可回收)
  → Release 构建 → 签名 → 退出旧实例 → 装进 /Applications → 拉起新版,耗时 3m40s,没有再手动补做。
  **实机目验**(agent,只截 Pulse 自己的窗口,看完即删;期间用户也在操作 Pulse,页面被切过一次):
  消耗页数字卡标题「Claude Code 用量」一行放得下;走势图图例「Claude Code」「ZCode」;日历脚注
  「Claude Code 与 ZCode 合计」;项目榜单展开 Vela 的明细里「来源」一行是「Claude Code 66%」「ZCode 34%」
  (截图与无障碍文本一致);设置 → 通用 →「AI 助手查询(MCP)」说明写「AI 客户端(Claude Code / ZCode 等
  支持 MCP 的工具)」。**没有亲眼看的**(只经编译与代码核对):走势图悬停浮层的分项名、消耗页两种
  空态说明、「重新扫描」悬停说明、清理项「CodexBar 用量历史」的说明、AI 查询工具自查文本的会话行。
  目验时我打开的设置窗口已关掉;主窗口停在智能体页、Vela 明细展开处。
