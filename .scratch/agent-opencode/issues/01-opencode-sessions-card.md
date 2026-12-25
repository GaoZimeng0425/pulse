# 01: OpenCode 接入智能体页会话卡(第三个智能体来源)+ 模型名三级解析

**What to build:** 2026-12-25 对比 WhatsUp(github.com/satyam-mishra-pce/whats-up)实现后,
agent 提了「模型名多信源解析」的建议,用户拍板「可以先加 opencode」。改之前:智能体页
「会话」子页只有 Claude Code 与 ZCode 两张卡,本机跑着 opencode 时页面上看不到它。改之后:
多一张「OpenCode」卡,一个在跑的 opencode 实例一块——项目 / worktree / 分支、会话标题、
agent 名 · 模型 · 运行时长 · pid,右侧是本会话的 token 读数。

**Blocked by:** None (can start immediately).

**Status:** done(2026-12-25,develop@b8f276d;Release 已装机,目验归用户。立票即分诊:用户拍板已定。
冗余搜查:agent-tab/01 当初
「opencode / codex / gemini 本机零 / 纯历史数据,不做」——本票对 opencode 解除该条
(本机现装 v2.6.7,2026-12-25 有会话写入);codex / gemini 维持不做。`.out-of-scope/agent-cost-and-last-active.md`
相关:会话卡不显示美元成本与精确「最后活跃」时刻,本票遵守。分类 enhancement。)

## Agent Brief

**Category:** enhancement

**Summary:** 智能体页会话子页新增 OpenCode 卡:按在跑的 opencode 客户端进程逐个出块,
模型名按「CLI 参数 → 会话库 → 配置默认值」三级解析。

**Current behavior:**

会话子页 = Claude Code 卡(pid 键注册表 `~/.claude/sessions/<pid>.json` + jsonl 尾读)
+ ZCode 卡(`~/.zcode/cli/agents/` 的 metadata)。两家之外的 agent 一律不出现。Claude 行的
模型名来自 jsonl 尾读的用量记录(新会话未发首条请求时没有);ZCode 行不显示模型。

**本机实测(2026-12-25,opencode v2.6.7;实施前如与本节不符以实测为准并回填本票):**

- **进程形态**:后台服务是独立进程,实测
  `…/@opencode/cli/bin/opencode.exe serve --service`,父进程 launchd,工作目录是家目录;
  会话、工具执行都归它所有。TUI 与 `opencode run` 只是客户端。可执行 basename 是
  `opencode.exe`(bun 安装布局),不是 `opencode`。
- **会话库**:`~/.local/share/opencode/opencode.db`(SQLite WAL)。现行表 `session_v2`
  (旧表 `session` 2026-07 之后停更,读侧要能回落)。用到的列:`id` / `parent_id`(子会话)
  / `directory` / `title` / `agent` / `model`(JSON:`{"id","providerID","variant"?}`)
  / `time_created` / `time_updated`(毫秒)/ `time_archived`
  / `tokens_input` `tokens_output` `tokens_reasoning` `tokens_cache_read` `tokens_cache_write`。
  状态列(`time_busy` / `time_idle` / `time_suspended`)本机全空——**不从中推断忙闲**。
- **配置**:全局 `~/.config/opencode/opencode.json(c)`;项目级 `opencode.json(c)` 或
  `.opencode/opencode.json(c)`,自工作目录向上逐级找,近者覆盖远者,`.opencode/` 里的覆盖
  同级的直接配置。JSONC(允许注释与尾逗号)。顶层 `model` = `provider/model`(根默认值
  不带 `#variant`);值可含 `{env:NAME}` / `{file:path}` 替换。
- **CLI**:顶层 `opencode` 没有模型参数;`opencode run --model X` / `-m X`,值
  `provider/model[#variant]`。
- `OPENCODE_MODEL` **不是** OpenCode 原生读取的变量(官方文档里只是 `{env:…}` 替换的示例)
  ——不做环境变量源;也不读别的进程的环境(里面有密钥)。

**Desired behavior:**

1. **实例识别**(每轮心跳,纯函数):可执行 basename 去掉 `.exe` 后等于 `opencode`,且
   argv[1] 属于以下之一才算在跑的实例——为空 / 以 `-` 开头 / 路径形态(TUI);`run`;
   `mini`;`acp`。`serve` 与其余子命令(`service` / `session` / `upgrade` / `auth` …)是
   短命或非会话进程,不算。用白名单而不用黑名单:将来新增的子命令默认不算实例。
2. **进程 → 会话**:候选 = 顶层(`parent_id` 为空)、未归档、`directory` 等于进程工作目录
   的会话。优先取「进程启动后创建的」里最新创建的一个(启动时刻容差 5 秒);没有则取
   `time_updated` 最新的(恢复 / 续上的旧会话);都没有 = 无会话。子会话数 =
   `parent_id` 等于该会话 id 的行数。
3. **模型名三级解析**(先命中先用,来源留痕):① CLI 参数(`run` 的 `--model X` /
   `--model=X` / `-m X`);② 会话库 `model` 列;③ 配置默认 `model`(项目链 → 全局,按上面的
   覆盖顺序;值含 `{` 的替换语法不解析,视为未知)。显示名 = 模型 id,带 variant 时后接
   `#variant`(如 `glm-5.3#max`);提供方不进显示名。
4. **卡片**:卡头「OpenCode」+「N 个实例」;空态「没有在跑的 OpenCode」。每块复用会话块的
   既有零件(`AgentSessionTile` / `AgentSessionMetric` / `ChipView`):
   - 名 = 项目名(工作目录经 `AgentSessionLocation` 折回主仓),worktree / 分支 / 未提交 chip
     与另两家同源(`gitStatuses` 查表,工作目录集合纳入 OpenCode);
   - 摘要 = 会话标题(单行、截 120 字符;无会话不画);
   - 元信息 = agent 名 · 模型 · 运行时长 · 子会话 N · pid(缺失项省略,不占位);
   - 名称后一枚灰色 inline 芯片写启动形态(`TUI` / `run` / `mini` / `acp`)——客观状态用灰,
     不写「在跑 / 空闲」(忙闲不可知);
   - 右侧读数:标签「Token」+ 数值(本会话五桶合计,`AgentTokenFormat` 短型;无会话写「—」),
     注脚「输入 X · 输出 Y」(输入 = input + cache_read + cache_write,输出 = output + reasoning;
     合计为 0 写「尚无请求」,无会话写「未找到会话记录」),不画 meter。
5. **读盘节奏**:沿用会话模块既有两道闸(智能体页可见才盘点、≥5 秒一轮、utility 任务单飞)。
   会话库只在本轮有在跑实例时查,按实例工作目录查;配置文件按「路径 + 修改时间」缓存,
   没改不重读。库只读(`PRAGMA query_only`,busy 3 秒,ZCode 用量库同款);表 / 列不识别
   安静返回空——schema 是 OpenCode 私有演进物。
6. **顺带收编**:能耗卡的内置识别表加 `opencode` → OpenCode(前缀匹配,`opencode.exe` 即命中);
   消耗子页项目榜单的「在跑数」把 OpenCode 实例计入(每实例计 1)。

**Key interfaces:**

- `OpenCodeInstanceDetector`(新,纯函数):`[RawProcess]` → `[OpenCodeInstance]`
  (pid / 工作目录 / argv / 启动时刻 / 启动形态)。
- `OpenCodeSessionRecord`(新):会话库一行的值类型;`model` 列的 JSON 解析与 malformed → nil。
- `OpenCodeModelResolver`(新,纯函数):实例 × 会话记录 × 配置默认值 → `(显示名, 来源)`。
- `OpenCodeSessionCatalog`(新,纯值编排,节流 + 配置 mtime 缓存):与 `AgentSessionCatalog`
  平行,不往它里面塞分支。
- `OpenCodeSessionReading`(新 IO 缝):按目录取会话行、列 / 读配置文件。Live 实现挂在
  `LiveAgentSessionReader` 上;预览的惰性读源给空实现。
- `AgentSnapshot` 加 `opencodeSessions: [OpenCodeAgentSessionStatus]`;`AgentSessionCatalog.update`
  现在只收存活 pid 集合,要改为能拿到进程的身份三元组与启动时刻(OpenCode 靠它们识别)。
- `AgentUsageWindow.liveProjectCounts(claudeSessions:zcodeSessions:)`:加带默认值的
  `opencodeSessions` 参数,既有调用方与测试不改也编译。

**Acceptance criteria:**

- [x] 实例识别:`opencode.exe serve --service` 不算;`opencode`(TUI)/ `opencode .` /
      `opencode --standalone` / `opencode run …` / `opencode mini` 算;`opencode session list`、
      `opencode service status`、可执行名不含 opencode 的进程不算
- [x] 进程 → 会话:启动后创建的优先于更早的;恢复的旧会话按 `time_updated` 取最新;
      子会话与已归档会话不入选;别的目录的会话不入选;子会话数正确
- [x] 模型三级:CLI 参数压过会话库,会话库压过配置;`model` 列带 / 不带 variant、畸形 JSON
      三种都有断言;JSONC(注释 + 尾逗号)能读出 `model`;值含 `{env:` 时返回未知;
      项目级配置压过全局,`.opencode/` 里的压过同级直接配置
- [x] token 读数:五桶合计与输入 / 输出口径有断言;全 0 与无会话两种空态文案不同
- [x] Live 读源:合成库(测试内建 `session_v2` 表)按目录查出行;库缺失 / 表缺失 / 旧表
      `session` 回落三种路径有断言
- [x] 会话子页在主窗口与弹窗(紧凑档)都出第三张卡;无实例时空态;预览不读盘
- [x] `xcodegen generate` → `sh scripts/check.sh` 全绿(报告引用脚本退出码与日志)
- [ ] 用户目验:本机起一个 `opencode`(TUI 或 `opencode run`)→ 智能体页「会话」子页
      出现 OpenCode 卡,项目 / 模型 / token 与实际一致;退出后 ≤ 下一轮刷新下榜

**Out of scope:**

- token 账本(消耗子页)接入 OpenCode:要定第三家来源的分区色与五桶归一口径,另立票
- ZCode 行显示模型、Claude 行改用多信源(Claude 现有尾读已够用)
- 忙闲状态、读其他进程的环境变量、会话正文
- 对 OpenCode 进程动手(结束 / 冻结)

## Comments

- 2026-12-25 立票即分诊(agent 会话)。来源:WhatsUp 实现对比后 agent 提的三条建议里用户
  拍板「1 可以先加 opencode」。探针:读 opencode.db 表结构(未读正文)、`opencode --help` /
  `run --help` / `service status`、短暂 `service start` 看进程形态后 `service stop`
  (前后 launchd 无登记、服务配置 `{}` 未变)。官方文档(opencode.ai/docs/config、/cli)
  核对配置覆盖顺序与 `OPENCODE_MODEL` 的性质。
- 2026-12-25 实施完成(分支 `feat/agent-opencode`)。验收 1–5 各有断言(核心包
  `OpenCodeSessionModelTests` 34 例 + `AgentUsageWindowTests` / `SessionGitStatusTests` 各 1 例;
  app 侧 `AgentSessionReaderTests` OpenCode 5 例、`AgentSessionFeatureOpenCodeTests` 3 例、
  `AgentEnergyTableTests` 1 例);验收 7 的门禁记录见本条末;验收 6 是界面(预览可见,
  装机目验归用户)。
  与 Key interfaces 的两处出入,以实现为准:
  - 没改 `AgentSessionCatalog.update` 的入参。OpenCode 另走
    `OpenCodeSessionCatalog.update(reader:processes:now:)`,直接收整张进程表,由功能模块在
    同一次后台盘点里一并推进——Claude / ZCode 的既有路径零改动。
  - `AgentSessionFeature` 多一个 `opencodeReader: (any OpenCodeSessionReading)?`,nil = 不盘点
    OpenCode(既有测试与预览不用改)。Live 装配里它与 Claude / ZCode 的读源是同一个
    `LiveAgentSessionReader` 实例。
  token 注脚的三态文案收在模型的 `tokenCaption`(核心包,可断言),视图只转发。
  门禁:`xcodegen generate` 后 `sh scripts/check.sh` 退出码 0(耗时 119s;核心包 1169 + app 555
  = 1724 例,0 失败;日志 `<worktree>/build/check.log`)。其间一次假红:既有
  `AgentSessionFeatureGitTests.testChangedDirSetUsesShortInterval` 在 12 核机器 1 分钟负载
  190–290 时被 2s 墙钟期限饿过(退出码 65,单跑 7 例全绿)。该文件「等某事发生」的预算统一
  放宽到 10s(有上限;反向等待不动)——采不采、按哪档节流由注入的 takenAt 决定,断言没变。
- 2026-12-25 两轴审查(code-review,固定点 develop@09ceebd)。
  - **Spec 轴抓到一处真问题,已修**:近层配置的 `model` 是替换语法(`{env:…}`)时,原实现把它
    当成「没定义」继续往远层找,界面显示全局模型——绕过了「近者覆盖远者」。改为三态
    `OpenCodeConfig.DefaultModelOutcome`(定不了 → 看下一份 / 解不出 → 到此为止,结果未知 /
    模型),缓存项存结局;新增 2 例断言(`testConfigOutcomeSeparatesUndefinedFromUnresolved`、
    `testCatalogStopsAtNearerConfigWhoseModelIsUnresolved`)。
  - **Standards 轴**:硬违规 1 条已修——测试假读源 `FakeOpenCodeReader` 的 `@unchecked Sendable`
    前提补进注释(CODING_STANDARDS 并发纪律)。判断题采纳 2 条:两处「去空白 → nil」帮手合一
    (`trimmedNonBlank`)、启动形态的悬停说明挪到 `LaunchMode.help`(与 `label` 同处)。判断题
    1 条不采:token 列缺失与真 0 都读作 0——票面把「列不识别」交给安静返回空这一档,可接受。
  - 票面字面之外的两处实现选择,记档:① 实例的目录集合变了(新目录里起了一个)不等 5 秒、
    当场查库——新实例不该晚一个周期才上榜,每轮至多一次,仍受「页面可见才盘点」约束;
    ② 可执行名大小写不敏感(`OpenCode.exe` 也认),与能耗识别表同口径。
- 2026-12-25 合入 develop@b8f276d。合并后钩子没触发——本克隆共享的 `.git/hooks` 里只有 git
  模板、`core.hooksPath` 未设,AGENTS.md 写的三道 git 闸门(pre-commit / pre-merge-commit /
  post-merge)都没装(提交前的 lint / xcodegen / 全量检查本次全部手动跑过,结果绿)。按钩子
  内容手动补做:`sh scripts/gc-build.sh`(无可回收,退出码 0)+ `sh scripts/build.sh`
  (构建 / 重签 / 安装成功;末步拉起报 -600——刚退出旧实例即 open 的竞态,手动 `open`
  一次即起,期间 Pulse 停了约两三分钟)。`build.sh` 的证书有效期检查报「仅剩 -307 天」是
  误报:登录钥匙串里有两张同名 Apple Development 证书(一张 2026-02-21 已过期、一张到
  2027-12-24),检查按名字取第一张取到了过期那张,实际签名用的是有效那张。
