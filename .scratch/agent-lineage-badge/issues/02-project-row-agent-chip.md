# 02: 项目行名称后标「由哪个 AI 助手拉起」

**What to build:** 改之前:组排行里的项目行(Vela / octok-client …)只写名字、进程数、内存,高负载时
多一枚红色「最忙进程」芯片——看不出这个项目此刻是哪个 AI 助手在跑;01 号票加的助手芯片只在
展开后的进程行里,项目行本身没变。改之后:项目行名字紧跟一枚灰色小芯片写助手名
(`Vela [Claude]`),不用展开就看到谁在这个项目里干活;红色最忙进程芯片照旧。

**Blocked by:** 01(同一识别表与父链判定)。

**Status:** done(2026-12-26,develop@2713f7d;Release 已装机,agent 已对实机窗口目验,用户复验随意。立票即分诊:2026-12-26 用户目验 01 后反馈「还是只显示 java,没显示
claude code 标识」——01 按用户当时选的「只标下钻进程行」做的,芯片在展开后的行里,用户看的
是项目行。给三个方案后用户拍「名称后加灰色助手芯片」。冗余搜查:同题只有本票;
`.out-of-scope/` 无相关条目(01 的 Out of scope 原列「项目组行汇总芯片——用户拍板只标
下钻行」,本票即用户改拍)。分类 enhancement。)

## Agent Brief

**Category:** enhancement

**Summary:** 项目组行名字之后加一枚灰色 inline 芯片,写拉起组内进程的 AI 助手名(按进程数
降序);弹窗与主窗口两条排行路径都带。

**Current behavior:**

`RankingRowView` 的名称行 = 名字 + 弹性空隙 + 徽章(高负载时的红色最忙进程芯片,贴 meter);
`RankingListRow` 被组排行与只读的模块排行共用。项目行没有任何助手信息。01 号票的
`ProcessRowModel.agentName` 只在展开后的进程行上画。

**Desired behavior:**

1. **哪些行**:只标**项目组**的行。孤儿组 / 后台服务组是跨来源的聚合,「其中某个进程是某
   助手拉起的」不代表整组,不标;App 组的行不标(组本身就是那个 App)。
2. **标什么**:组内进程里,沿父链找得到助手祖先的那些,按助手计数;芯片文案取按进程数降序
   的助手名——一个写名字(`Claude`),两个用「·」连(`Claude · ZCode`),三个及以上只写前
   两个再加「等」。计数**不做**进程行那两条省略(01 的组即助手 / 宿主徽标已点名):汇总
   要的是「组里有多少进程出自这个助手」,被省略的 Zcode Helper 也算 ZCode。
3. **位置**:紧跟名字(名字与芯片间距 4),红色最忙进程芯片仍在名称区最右贴 meter,两者
   互不挤占。名字长时名字尾部省略,芯片取理想宽度不被压缩。
4. **样式**:统一 `ChipView` 的 `.inline` 形态、`{colors.ink-tertiary}`(客观事实用灰),与 01
   的进程行芯片同款;悬停说明「Claude 拉起 76 个、ZCode 拉起 1 个,共 119 个进程」。
5. **两条路径都带**:弹窗排行卡(`RankingCardView`)与主窗口 / 弹窗的原生列表
   (`MetricTabNativeRows` → `RankingGroupCell`)是同一个行组件 `RankingRowView`。
6. **不改**:行序、数值、高负载标红、最忙进程芯片、内存口径行。
7. **开销**:汇总按行现算(只对项目组算),沿 01 的逐 pid 记忆化;非项目组直接返回 nil。

**Key interfaces:**

- `DrilldownState.agentSummary(for:) -> GroupAgentSummary?`(PulseCore,纯函数):项目组 →
  助手名计数 + 芯片文案 + 悬停说明;其余组 nil。
- `RankingListRow.nameChip: RankingNameChip?`(默认 nil,模块排行等既有调用方不改也编译):
  名字后的灰色 inline 芯片。
- `RankingRowView` / `RankingGroupCell` 加 `agentSummary: GroupAgentSummary?`;
  `RankingCardView` 与 `GroupRankingRowsSpec` 加取数闭包
  `agentSummary: (ProcessGroup) -> GroupAgentSummary?`,由 `DashboardView` / `MainWindowView`
  接到 `monitor.drilldown`。

**Acceptance criteria:**

- [x] 汇总:项目组按助手计数;一个 / 两个 / 三个及以上助手的芯片文案各有断言;计数相同按
      名字升序;悬停说明文案有断言;包含进程行上被省略的 Zcode Helper
- [x] 只标项目组:App 组(含 Zcode 这种助手 App)、孤儿组、系统组 → nil;项目组里没有助手
      拉起的进程 → nil
- [x] 行组件:项目行名字紧跟灰色 inline 芯片;高负载时红色最忙进程芯片仍在名称区最右
      (预览);非项目行与只读的模块排行不带
- [x] 弹窗排行卡与原生列表两条路径都出(预览 + 代码同一行组件)
- [x] DESIGN.md 同步(芯片条目「客观状态用灰」的清单、排行列表一条)
- [x] `xcodegen generate` → `sh scripts/check.sh` 全绿(报告引用脚本退出码与日志路径)
- [ ] 用户目验:Vela 这类助手在跑的项目,不展开就能在名字后看到 `[Claude]` 展开后的进程行
      芯片照旧

**Out of scope:**

- 孤儿组 / App 组 / 系统组的助手标识
- 芯片显示进程数(`Claude ×76`)——行宽有限,数字放悬停说明
- 点芯片做任何事(筛选 / 跳转)

## Comments

- 2026-12-26 立票即分诊(agent 会话)。探针(只读,一次性):`~/Learn/mine/Vela` 此刻 85 个
  进程,76 个沿活父链可标 Claude、1 个 ZCode、8 个不可标;截图里红色 `java` 是今天 15:30
  启动、父进程已是 launchd 的守护进程——它的来历只有 Pulse 记到出生才认得,所以「最忙进程
  芯片改写助手名」的方案解决不了用户截图里的情况,这也是推荐本方案的原因。
- 2026-12-26 实施完成(分支 `feat/agent-lineage-badge`)。`DrilldownState.agentSummary(for:)`(核心包,
  纯函数)出 `GroupAgentSummary`(计数、芯片文案、悬停说明);`RankingListRow` 加 `nameChip` 槽位
  (紧跟名字的灰色 inline 芯片,默认 nil,只读的模块排行不受影响);`RankingRowView` /
  `RankingGroupCell` / `RankingCardView` / `GroupRankingRowsSpec` 依次接一个取数闭包,弹窗
  (`DashboardView` 两处)与主窗口(`MainWindowView`)都接到 `monitor.drilldown`。断言:
  `DrilldownStateTests` 加 4 例(计数与文案 / 单助手 / 三个及以上加「等」与同数按名序 /
  只标项目组)。DESIGN.md 两处同步(芯片「客观状态用灰」清单、排行列表一条)。
  门禁:`xcodegen generate` 后 `sh scripts/check.sh` 退出码 0(耗时 207s;核心包 1219 + app 558
  = 1777 例,0 失败;日志 `<worktree>/build/check.log`)。
- 2026-12-26 合入 develop@2713f7d(合并后的代码树与过门禁的分支顶端一致);两轴审查无硬违规、无缺失
  (判断题三条均「暂不必改」:每行现算的开销、与 `rows(for:)` 的一处同形、failable init 不校验
  计数合计)。合并后钩子仍未装,手动补做回收与安装(均退出码 0)。
  **实机目验**(agent,屏幕录制与辅助功能权限均已具备、未弹授权框):重开主窗口、切到 CPU 页、
  只截取 Pulse 窗口——「当前最忙」里 Vela 行显示为「Vela [Claude · ZCode] 121 进程 · 14.6 GB …
  红色最忙进程芯片 … 259%」,后台服务 / ZCode / Xcode 等非项目行无芯片;截图看完即删。
  注:助手名取自识别表(`Claude`,与能耗卡、进程行芯片同一张表),不是「Claude Code」。
- 2026-12-26 目验反馈跟进(用户):见 01 票面同日记录——识别表把命令行 claude 改叫「Claude Code」,
  项目行芯片随之写成「Claude Code · ZCode」(比原来长约 5 个字符);装机后实机截图确认行内不挤。
- 2026-12-26 合入 develop@39e3903(合并后的代码树与分支顶端一致)。
  **门禁顺序出了错,如实记**:分支上那次 `sh scripts/check.sh` 实际退出码 65(app 侧
  `AcceptanceAnchorEndToEndTests` 超过 1 分钟执行时限;check.sh 的摘要行仍写「失败 0」,只有退出码
  看得出来)。agent 误读了上一次门禁留下的 `build/check.exit`(`exit=0 elapsed=207s`),当作本次全绿,
  据此提交并合并——合并发生在门禁确认之前,发现时已合并并装机、尚未推送。
  事后在合并树上补验:同一棵树单跑该用例,负载约 340–365 时两次超时、负载约 130 时 15s 通过
  (退出码 0);当时机器 12 核、1 分钟负载 365、交换区 12 GB 用了 10.9 GB,探针里一轮全机进程枚举
  从 0.1–0.7s 慢到 5 分钟跑不完。最终负载 25 时完整门禁退出码 0(97s;lint + 自测 51 + 核心包 1220 +
  app 558 = 1778 例,0 失败;日志 `<develop worktree>/build/full-192628.log`)。结论:超时是整机
  过载所致,与本次改动无关。
  **泄漏**:该用例被中断(超时或被上限杀掉)时清场代码不执行,三次运行各泄漏「宿主 zsh + 3 个
  node 忙循环」共 12 个进程,最久空转 96 分钟。已用带闹钟的枚举探针(只按 argv 字面量匹配)发
  SIGTERM 清掉,复扫 0 残留;最后一次门禁后复扫也是 0。这是用例自身的清场缺口(此前票面已记
  「曾泄漏 4 个循环烧了整夜」),建议单独立票,未立。
  **装机**:合并后钩子仍未装,手动 `sh scripts/gc-build.sh`(退出码 0,无可回收)+
  `sh scripts/build.sh`(退出码 1:构建 / 签名 / 拷进 /Applications 都成功,只有末尾「拉起 Pulse」
  报 -600)。-600 的来由:被脚本优雅退出的旧实例(pid 7174)卡在退出态(`ps` STAT=`E`)约 15 分钟,
  期间 `open` 三次都是 -600、Pulse 没在运行;它退出后 `open` 一次成功。卡在 E 态的根因没查明
  (未取内核栈)。同一状态下 `ps -ax` / `pgrep` 会挂住数分钟,单查用 `ps -p <pid>` / `kill -0`。
  **实机目验**(agent,屏幕录制与辅助功能权限均已具备、未弹授权框):拉起新版(pid 9157)后重开主窗口、
  切到 CPU 页、只截 Pulse 窗口——Vela 行为「Vela [Claude Code · ZCode] 141 进程 · 16.6 GB …
  红色 swiftpm-…-helper … 441%」,名字、灰色芯片、红色最忙进程芯片同行不挤;孤儿进程 / ZCode /
  DoubaoIme / Herdr 等非项目行无芯片;截图看完即删。
  Mimosa 完整审计对该合并树重跑:0 findings,但调用图仍是部分覆盖,不作安全结论。
