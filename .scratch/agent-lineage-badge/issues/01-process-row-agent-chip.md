# 01: 下钻进程行标「由哪个 AI 助手拉起」

**What to build:** 改之前:展开一个项目组,进程行只有「进程名 · pid · CPU% · 内存」(来自 .app
容器的行带宿主 App 徽标)。`zsh`、`java`、`clang`、`node` 这些行看不出是谁拉起的——只有点开
某一行、看详情里的「父链」才知道。改之后:助手拉起的进程,pid 后多一枚灰色小芯片写助手名
(`zsh  4821  [ZCode]`);弹窗下钻与主窗口进程表是同一个行组件,两处都带;不是助手拉起的行
不带。

**Blocked by:** None (can start immediately).

**Status:** done(2026-12-26,develop@a4321a5;Release 已装机,目验归用户。立票即分诊:2026-12-26 用户在三个方案里拍「只标下钻进程行」。
冗余搜查:`.scratch` 里「助手 / agent」与「徽标 / 父链 / 下钻」同时出现的票都在讲别的
(用量页、菜单栏徽标滞回、launchd 归属、下钻骨架),无同题票;`.out-of-scope/` 两条均无关。
分类 enhancement。)

## Agent Brief

**Category:** enhancement

**Summary:** 展开后的进程行,对「沿父链能找到 AI 助手祖先」的进程标出助手名;识别表与能耗卡
共用一份。

**Current behavior:**

助手名 → 进程名的识别表只有能耗卡在用(`AgentEnergyTable`,app target):按进程名把能耗
归到助手头上。下钻行模型 `ProcessRowModel` 有 `hostBundlePath`(宿主 App 徽标,
project-visibility/02),没有「谁拉起的」这一项;父链只在点开某行后的详情里以面包屑出现
(`ParentChainQuery`)。

**探针(2026-12-25,一次性未入库;只读 pid / 父 pid / 可执行路径 / cwd,未读 argv 与环境):**

- 把 `~/Learn/mine` 假设为项目根:109 个项目进程里 83 个(75%)沿**活**父链能找到助手,
  Claude ×67、ZCode ×16。ZCode 拉起的进程经「ZCode Helper」命中(`zcode` 前缀)。
- 未标的 26 个(zsh ×13、node ×3、java ×2、swift-package ×2、adb、clang 等)混了两类:
  不是助手拉起的(用户自己的终端)与父链已断的(双 fork 的守护进程,如 adb、Gradle)。
  后者 Pulse 的出生登记能补回一部分——探针没做,本票做。
- 按 Pulse 现配的项目根(2026-12-25 只有 `octok-client` 一个)则项目组里仅 1 个进程。

**Desired behavior:**

1. **判定**:从进程自身起逐级向上,第一个名字命中识别表的即所属助手(「沿父链找到的最近的
   助手进程」)。上行口径与父链面包屑一致:先走快照里的活 ppid 链;链断(中间父已死)或
   被重挂 launchd(现父 = 1 但出生记录另有亲父)时,从出生登记续走。到 launchd / 无记录 /
   成环 → 不标。**不照面包屑的规则在 bundle 祖先处停**:Xcode 工具链的 xcodebuild / clang
   可执行本身就在 Xcode.app 里,拉起它的助手在更上一层(实施中由测试发现并更正)。
2. **识别表**:能耗卡那张表**上移到核心包**成唯一出处(`AgentNameTable`),表项一字不改;
   `AgentEnergyTable` 改调它。助手名与能耗卡因此永远一致。
3. **展示**:pid 之后(宿主 App 徽标之后)一枚灰色 inline 芯片写助手名——统一 `ChipView` 的
   inline 形态、`Surface.inkTertiary`(客观事实用灰,同 OpenCode 启动形态芯片);悬停说明
   「由 <助手名> 拉起(沿父链找到的最近的助手进程)」。
4. **省略**(镜像宿主徽标「组即宿主时省略」),两种重复都不画:组本身就是那个助手 App 时
   (App 组的显示名命中同一个助手名,如 ZCode / Cursor 组);宿主徽标已经点了同一个助手时
   (项目组里的 Zcode Helper 行已有「ZCode」宿主徽标,不叠第二枚)。宿主是别的 App、拉起它
   的是助手时(xcodebuild ← Claude)两者都留。
5. **不改**:归属判定(助手拉起的进程仍记到项目头上,2026-10-25 拍板)、行序、搜索过滤、
   进程详情。
6. **开销**:只在展开的组上现算,同组内共享祖先走本地记忆化;采样轮里不为未展开的组做
   任何额外工作。

**Key interfaces:**

- `AgentNameTable`(新,PulseCore,public):`entries` / `agent(for processName:)`。
- `AgentAncestryQuery`(新,PulseCore,纯函数):pid → 最近的助手名。
- `ProcessRowModel.agentName: String?`(默认 nil,既有构造点零改动);`DrilldownState.rows(for:)`
  填充并执行省略规则。
- `ProcessRowView`:宿主徽标之后的新分支。

**Acceptance criteria:**

- [x] 识别表上移:表项不变,能耗卡既有断言照过(改为断言核心包的那张表)
- [x] 父链判定:自身名字命中 → 标自己;祖先命中 → 标最近的那个(助手套助手取近者);无助手
      祖先 → 不标;到 launchd / 成环安全终止;可执行在 .app 容器里的工具(Xcode 工具链)
      照样标到上一层 的助手
- [x] 链断续走:现挂 launchd 但出生登记的父是助手 → 标;登记链也断 → 不标
- [x] 省略规则:ZCode / Cursor 这类 App 组展开时行不带芯片;项目组、孤儿组照标;宿主徽标
      已点名同一助手时不叠第二枚
- [x] 行模型:项目组里助手拉起的行 `agentName` 为助手名,其余为 nil
- [x] 预览:下钻预览里有带芯片的行;主窗口进程表与弹窗下钻同一组件
- [x] `xcodegen generate` → `sh scripts/check.sh` 全绿(报告引用脚本退出码与日志路径)
- [ ] 用户目验:把 Pulse 所在目录加为项目根(或在 `octok-client` 里让任一助手跑一条命令),
      展开该项目组——助手拉起的行带灰色助手名芯片,自己终端里跑的不带;悬停有说明

**Out of scope:**

- 项目组行的汇总芯片(「ZCode ×16 · Claude ×67」)——2026-12-26 用户拍板只标下钻行
- 标到具体会话(哪个 Claude Code 会话 / 哪个 ZCode agent)
- 用户可配置识别表(能耗票已记「留后」)
- 历史页 / 告警按助手维度;OpenCode 后台服务的会话级归属

## Comments

- 2026-12-26 立票即分诊(agent 会话)。来源:WhatsUp 实现对比之后用户问「我们是做项目级的
  进程记录的,是不是可以标一下运行的是什么 agent?」。探针后给了三个方案(只标下钻行 /
  只标项目组行 / 两处都标),用户拍第一个。已知会误标的一类:Cursor 这类编辑器,它拉起的
  语言服务器等全部子进程都会标 Cursor——识别表怎么定是能耗卡既有口径,本票不另立。
- 2026-12-26 实施完成(分支 `feat/agent-lineage-badge`)。核心包新增 `AgentNameTable`(自 app target
  上移,12 个表项逐字未改)、`AgentAncestryQuery`(带逐 pid 记忆化的纯函数);`ProcessRowModel` 加
  `agentName`(默认 nil),`DrilldownState.rows(for:)` 填充并执行两条省略;行组件加一枚
  `ChipView`。断言:核心包 `AgentNameTableTests` 5 例、`AgentAncestryQueryTests` 10 例、
  `DrilldownStateTests` 加 4 例;app 侧 `AgentEnergyTableTests` 的表匹配用例随表迁入核心包。
  实施中由测试发现并更正的两处(均已回填上文):
  - 父链判定**不因 bundle 祖先止步**。最初照搬父链面包屑的规则(遇 .app 容器可执行即停),
    结果 Xcode 工具链的 xcodebuild / clang(可执行本身在 Xcode.app 里)永远标不到上一层 的
    助手——正是本功能要覆盖的场景。
  - 宿主徽标已点名同一助手时不叠第二枚。否则项目组里每个 Zcode Helper 行都是
    「图标 + ZCode」再跟一枚 `[ZCode]`。
  门禁:`xcodegen generate` 后 `sh scripts/check.sh` 退出码 0(耗时 356s;核心包 1214 + app 558
  = 1772 例,0 失败;日志 `<worktree>/build/check.log`;期间机器 1 分钟负载一度 368)。
- 2026-12-26 两轴审查(code-review,固定点 develop@bc7b5bb)。
  - **Spec 轴**:无缺失、无范围蔓延;两处轻微——活链一处 MARK 注释没跟上「不在 bundle 祖先
    处停」的更正(已修);省略规则按宿主**目录名**判是否同一助手,而徽标显示名实读
    CFBundleName,两者不一致时可能漏抑制(核心包读不到 CFBundleName 的取舍,已注在代码里;
    ZCode / Cursor 这类目录名与显示名仅大小写之差的不受影响,表内匹配不分大小写)。
  - **Standards 轴**:无硬违规。判断题:与既有 `ParentChainQuery` 的两段上行循环形状相近,
    结论是保持各自独立——终点规则(命中助手即止 vs 到 bundle 祖先)与逐点动作(查表 vs 收名)
    都不同,参数化合并会把那处有意不同藏进开关;记忆化表改为只记还在快照里的 pid(已退出的
    祖先单独来查恒为 nil,不替它记结论),并补一条「带记忆化逐 pid 查与各自单查结论相同」
    的断言;`rows(for:)` 每次渲染现算的开销经组内记忆化摊薄,判断可接受。
  最终门禁:`sh scripts/check.sh` 退出码 0(耗时 149s;核心包 1215 + app 558 = 1773 例,
  0 失败;日志 `<worktree>/build/check.log`)。
- 2026-12-26 合入 develop@a4321a5(合并后的代码树与过门禁的分支顶端一致)。合并后钩子仍未装
  (见 agent-opencode/01 票面),按钩子内容手动补做:`sh scripts/gc-build.sh`(退出码 0)+
  `sh scripts/build.sh`(退出码 0,Pulse 已从 /Applications 重新运行;特权助手代码指纹未变,
  系统批准继续有效)。
- 2026-12-26 目验反馈跟进(用户):项目行芯片上线后用户反馈「没显示 claude code 标识」「安装了吗?
  还是没有啊」——其截图里芯片已在(`Vela [Claude · ZCode]`),没对上的是叫法:识别表写的是
  `Claude`。改表:`claude*` → 「Claude Code」(与会话卡卡头同一个叫法;这台机器上只有命令行
  claude,未装 Claude 桌面 App),`claude helper*`(桌面 App 的 Helper)仍归「Claude」;桌面 App
  主进程与命令行同名,按进程名分不开。连带三处显示名一起变:能耗卡、进程行芯片、项目行芯片
  (上文「表项不变」指上移时逐字未改,此后这一条是有意改动);断言同步,`AgentNameTableTests`
  加 1 例。
