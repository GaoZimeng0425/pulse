# 01: 孤儿滞留告警(第六条内置告警规则)

**What to build:** 改之前:孤儿进程在组排行里标橙,但没有任何提醒——人不在看排行,就不知道
有个进程的父进程已经没了、它自己还一直留着(典型:agent 退出后遗留的 dev server、构建
进程)。改之后:设置 → 告警 多一条「孤儿进程滞留」(默认关,阈值默认 30 分钟);开着时,
某个进程成为孤儿并滞留超过阈值,就发一次告警:「「node」已成为孤儿 35 分钟,确认是否
还需要。」点通知落 CPU 页(孤儿组所在的组排行)。

**Blocked by:** None (can start immediately).

**Status:** done(2026-12-25,develop@7662e76;Release 已装机,目验归用户。立票即分诊:用户 2026-12-25 拍板「加」。冗余搜查无同题票——
`.scratch` 里「孤儿」的命中都是卸载残留 UI,另一个概念;`.out-of-scope/` 无相关条目;
分类 enhancement。)

## Agent Brief

**Category:** enhancement

**Summary:** 新增逐进程判定的「孤儿滞留」告警规则;喂食值 = Pulse 观察到该进程成为孤儿起
经过的秒数。

**Current behavior:**

五条内置规则(系统负载 / 组 CPU / 新组内存 / 磁盘可用 / dev server 闲置),没有针对孤儿
的。孤儿在 Pulse 里聚合成一个组(`GroupIdentity.orphan`),只做橙色高亮。

**Desired behavior:**

1. 规则种类加 `orphanLinger`,人读名「孤儿进程滞留」;预设:方向 above、阈值默认
   30 分钟(种类原生单位 = 秒)、无持续时长要求、冷却 600 秒;默认关(与其余规则一致:
   规则默认全关,开规则才是主闸门)。
2. 主体**逐进程**:主体键 `orphan|<pid>`;每个孤儿进程独立判定、独立发、独立解除(与
   dev server 闲置同构)。进程退出、或不再是孤儿(重新归到项目 / App 等)→ 立即解除。
3. 滞留时长口径(GLOSSARY 新词条「孤儿滞留」):从 Pulse **观察到该进程成为孤儿**的那
   一轮起算,到当前轮经过的秒数。app 启动时已是孤儿的,从启动后首轮起算——更早的不可知,
   不臆断成进程启动时刻。pid 被复用(身份三元组变了)= 新主体,从头起算。
4. 触发:读数连续 3 次越阈(引擎既有进入条件);发出一次后保持「触发中」直到解除,不重复
   发(持续性告警的既有语义)。
5. 文案:标题「孤儿进程滞留」;正文「「<进程名>」已成为孤儿 <时长>,确认是否还需要。」
   ——进程名取 `PulseFormat.processName` 口径,时长取 `PulseFormat.duration`。无进程归因
   (告警主体自己就是那个进程,同 dev server 闲置)。
6. 出口:系统通知 + 应用内提示 + 日志 + 告警历史落库(mcp-eyes/02 的 `recent_alerts` 自然
   可答);**不进 NemoNotch 卡**(2026-11-01 拍板:卡只收「谁在消耗资源」类,dev server
   闲置同例)。
7. 落点:点通知 → CPU 页(`AlertRoute.cpu`,孤儿组所在的组排行)。
8. 设置页:规则行说明「进程成为孤儿后滞留超过阈值时提醒(逐进程判定;Pulse 启动后才观察到
   的从启动起算)」;阈值以**分钟**编辑(store 存秒)。
9. 存量兼容:配置按种类 rawValue 存 JSON,老配置里没有这一条 → 回落预设(开关关)。
   `AlertKind` 的 rawValue 是持久化契约,定了不改。

**Key interfaces:**

- `AlertKind.orphanLinger`:preset / title / route / isDataSourceWired。
- `AlertFeed.orphans([AlertOrphanSnapshot])`(`pid` / `name` / `lingerSeconds`);引擎
  `ingestOrphans`:消失解除 + 逐主体评估;主体键由 `AlertEngine` 上的静态函数给(单一出处)。
- `OrphanLingerTracker`(新,纯值):每轮吃孤儿组成员(带身份三元组)+ 时刻,维护「首次观察
  到是孤儿的时刻」表,吐出本轮 `AlertOrphanSnapshot`;不在场的移出。
- `AlertCenter.onRound`:从 `context.groups` 里找孤儿组,经 tracker 折出喂食。**规则关着也
  照常推进 tracker**——开关只拦评估,不拦计时;否则开了规则要再等一个阈值才响。
- `AlertNotificationContent.title` / `body` 新分支;`AlertOffenderAttribution.summarize` 对该
  种类返回 `.none`;`NemoNotchToastContent.make` 返回 nil。
- `AlertSettingsView` 的阈值输入与说明行新分支(分钟编辑)。

**Acceptance criteria:**

- [x] 引擎:同一孤儿进程滞留读数连续 3 次越阈后发出一次,之后不重复;进程消失立即解除;
      pid 复用的新主体从头计
- [x] tracker:首轮见到的从该轮起算;连续在场的读数随时刻增长;离场后再回来(同身份)按
      重新观察到起算;pid 复用(身份变)读数从头计
- [x] AlertCenter:规则关着时 tracker 照常计时;打开后下一轮即按既有滞留时长评估(不用再等
      一个阈值)
- [x] 文案:标题 / 正文与上面一致;不进 NemoNotch 卡(单测钉住 `NemoNotchToastContent.make`
      对该种类返回 nil)
- [x] 设置存储:老配置(无该键)解码后该规则为关 + 预设阈值;设置页以分钟编辑、store 存秒
- [x] GLOSSARY「历史与告警」下新增「孤儿滞留 (Orphan linger)」词条
- [x] `xcodegen generate` → `sh scripts/check.sh` 全绿(报告引用脚本退出码与日志路径)
- [ ] 用户目验:设置 → 告警 打开「孤儿进程滞留」、阈值填 0.1;在**项目根之外**的目录起一个
      会变孤儿的进程(如 `cd /tmp && nohup sleep 600 &` 后结束父 shell)→ 约十几秒后收
      告警;点通知落 CPU 页;结束该进程后应用内告警条消失

**Out of scope:**

- 孤儿的自动清理 / 一键清理(处置永远由人确认)
- 按孤儿组整体汇总告警
- 历史页的孤儿组曲线

## Comments

- 2026-12-25 立票即分诊(agent 会话)。来源:WhatsUp 实现对比后 agent 提的建议「通知直达
  历史尖峰 + 孤儿滞留告警」,用户拍板「加」。WhatsUp 的孤儿守卫默认宽限 5 分钟、可选自动
  清闲置孤儿;本票不取自动清理(与「处置永远由人确认」相悖),阈值默认取 30 分钟——Pulse 的
  孤儿口径已排除 App / 项目 / launchd 域,留下的多半是人该过问的,不必等太久;但也不短到
  一次正常的 agent 交接间隙就响。
- 2026-12-25 合入 develop@7662e76(与 02 同批;并入 agent-opencode/01 后在分支上重跑
  `sh scripts/check.sh`:退出码 0,1757 例 0 失败)。Release 已手动装机(合并后钩子未装,
  见 agent-opencode/01 票面)。审查(agent 会话):实现与票面一致。两处实施选择记档认可:
  pid 复用靠「滞留读数倒退」判别(喂食行只有 pid / 名 / 读数,引擎看不见身份三元组);
  mcp `recent_alerts` 的读数对该种类按时长格式化(否则落 default 被报成 CPU 百分比)。
