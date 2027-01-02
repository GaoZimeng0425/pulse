# Pulse — Agent instructions

## 流程约定

- 流程技能唯一出处 `.agents/skills/`(2026-11-26 用户拍板;`skills` CLI 的通用目录):`.zcode/skills/<名>` 是逐个指向它的软链,`.claude/skills` 整个目录软链到 `.agents/skills`。增删 / 升级技能只动 `.agents/skills/`(更新用 `bunx skills update -p --source mattpocock/skills`;新版 CLI 会删掉 `.zcode/skills` 里的软链,更新后跑 `git checkout -- .zcode/skills` 恢复),不要在 `.zcode/skills` 或 `.claude/skills` 里另放实体副本。
- 主流程(matt 技能):`/grill-with-docs` 问透想法 → 一个会话做得完就直接 `/implement`;做不完先 `/to-spec` 写规格、`/to-tickets` 拆工单,再逐张 `/implement`(每张之间 `/clear`)或整份 `/implement-spec` 并行做 → `/code-review` → 同一会话里 `/retro` 收尾。疑难 bug 从 `/diagnosing-bugs` 开始;大到路都看不清的先 `/wayfinder`;写 PR 正文用 `/pr`;拿不准用哪个 `/ask-matt`。分支、测试与合入仍照本文件。
- 议题 = `.scratch/<feature-slug>/` 下的本地 markdown(细则见 `docs/agents/issue-tracker.md`);triage 标签固定五个:needs-triage / needs-info / ready-for-agent / ready-for-human / wontfix(`docs/agents/triage-labels.md`);领域文档 = 根目录 `GLOSSARY.md` + `docs/adr/`(`docs/agents/domain.md`)。
- 写 / 改任何 SwiftUI 视图前先读根目录 `DESIGN.md`(原则与组件规范)和所在页主视图文件开头的页面规格:数值不在令牌表里 = 先补表再写码;`DESIGN.md` 只收原则和组件规范,某一页怎么实现写在该页代码旁的注释里,不进 `DESIGN.md`(判定法与三个词的定义见 `docs/adr/0011`);规范与页面规格里已定的样式不得静默改,要改先问用户。

## 对用户的汇报与交互(NemoNotch 同款,2026-10-25 用户立规)

- **摊选项先给背景**:给用户摆选择题时,第一段写背景——改之前用户看到 __ / 改之后用户看到 __;摊方案时再补——做错了用户会看到 __ / 我拿不准的是 __。**每个选项都要给优缺点**,不是只给推荐项的理由。背景先于任何设计、字段、实现细节。
- **主语是"用户身上发生什么"**,不用模块名 / 类名 / 文件名当主语;**一次只问一个要拍板的问题**。
- **提问分类器**:要问用户前先自问——答案是否"跑一下就能观察到"(行为 / 耗时 / 布局 / 输出)?能 → 做探针让结果说话,不问;只有真正的产品 / 偏好 / 单向门取舍留给人。
- **落地验证指引**:完工给一句「起 app 点哪里能看到它」;纯后台改动写怎么触发、在哪看出来。

## 代码工具选择

- 判断类代码标准(防御纪律/并发/权限 TCC/测试/注释)见根目录 `CODING_STANDARDS.md`——`/code-review` Standards 轴强制执行;机械项归 lint/测试,不两处重复。
- 找已知字符串 → grep 即可。
- 脚本/python 批量改文件:每处替换先 assert 锚点再替换——pattern 与格式化后的实际代码失配会**静默跳过**(2026-10 真案:registry 漏登让容器功能上线即死一天,测试/编译/lint 全绿);零散几处改用 Edit 工具,失配会大声失败。

## 分支

- 一律合回 `develop`;`p1-implementation` 已冻结别再合,`main` 只在用户明确要求时才动。
- 并行会话共享本 checkout:实施走独立 worktree,**一律建在本仓 `.worktrees/<slug>`**(`git worktree add .worktrees/<slug> -b feat/<slug> develop`;2026-10-26 用户拍板——worktree 在项目根内,按路径前缀归组的工具(Pulse 排行)才能把 agent 进程记到项目名下,`/tmp` 路径必 miss;`.worktrees/` 已进 .gitignore 与两 lint 排除),合并在 worktree 里做,绝不动共享 HEAD;只读看别的分支同样在 `.worktrees/` 下开 `--detach` worktree。hosted 测试挂死已双保险(test-hang-cure/01,2026-11-19):Debug 宿主换 Apple 开发证书签名,从根上不进会卡的 AMFI→syspolicyd 评估链;test.sh 双挂时自动转 `/tmp` 退路续跑(证据拷 `/tmp/pulse-hang-evidence/`),无需人工换道。
- 合入前:合进 `develop` 新提交 → `xcodegen generate` → `sh scripts/check.sh` 全绿;推送直接推 origin 不再询问(2026-10-22 用户撤销"推送先问";main 仍只在明确要求时动)。merge 真正落到 `develop` 后,post-merge hook 自动回收过期构建产物(`sh scripts/gc-build.sh`)并 `sh scripts/build.sh` Release 安装(应急 `PULSE_SKIP_BUILD=1` 跳过,`PULSE_HOOK_DEBUG=1` 干跑)。merge 命令裸跑、`echo $?` 看退出码再继续——接过滤管道会吞 `MERGE_HEAD exists` 类真错误(head 退出码恒 0)。
- 同批并行票先后合 `develop` 后,后合票核对先合票**新改 API 的调用面**——自动合并零冲突 ≠ 语义没打架(2026-11-10 实案:02 在用判定组感知化,03 总览聚合仍调旧路径版,编译与千余测试全绿看不见)。
- 分支保护由 hook 机械化(pre-merge-commit):`main` / `master` 禁止 merge 提交,`p1-implementation` 已冻结禁合;develop 合并来源白名单待分支命名收敛后再补。

## 构建与测试

- 连接库 `remote-link` 是 submodule:新 worktree / 首次合到含它的提交后先 `git submodule update --init`,否则构建找不到包。安卓副屏在 `android/`(见其 README)。
- 工程由 `project.yml` 生成:加 / 移文件后先 `xcodegen generate`,绝不手改 `project.pbxproj`。
- 纯逻辑写进 `Packages/PulseCore`(只依赖 Foundation / GRDB,不碰 AppKit / SwiftUI / Darwin 采集调用);Live 适配器、`@Observable` 功能模块与 SwiftUI 留在 app target。测试跟着被测代码走:核心测试放包里(`swift test` 不起宿主),Live / SwiftUI 薄壳测试放 `PulseTests`。
- 全量检查 `sh scripts/check.sh`(lint → 脚本自测 → 构建 → 测试);只跑测试 `sh scripts/test.sh [--only 套件]`;Release 安装 `sh scripts/build.sh`。
- **构建产物回收**(build-artifact-gc,2026-11-25 用户拍板):合并后钩子在装机前先跑 `sh scripts/gc-build.sh`。规则两条——①Xcode 系统目录里工程路径已不存在的 `Pulse-*`(哪个 worktree 在 Xcode 里打开过就留约 760M,worktree 删了它不删);②`.worktrees/*` **整个 worktree** 连续 14 天无写入时,删它的 `build/` 与各包 `.build` 的编译结果(`out`)。永不碰主目录、worktree 目录本身、依赖下载副本(缓存被清坏过,重拉拉不动)。**worktree 的 `build/` 不见了 = 被回收了,重新构建即可**,别当成事故排查。手动预览加 `--dry-run`;「删什么 / 绝不删什么」由 `scripts/test-gc-build.sh` 钉住(`check.sh` 第 2 步)。
- Swift lint 门禁:`sh scripts/lint.sh [--staged] [--fix]`(SwiftFormat `.swiftformat` 管美化,SwiftLint `.swiftlint.yml` 管 error 级检测);pre-commit 对 staged 自动修,工具缺失即拦截。改 `.githooks/` 下任何 hook 后重跑 `sh .githooks/install.sh`(副本自检会兜底)。
- **发布签名:Apple Development 证书(release-dev-signing,2026-11-22,取代 2026-10-24 的自签方案)**:`build.sh` 默认身份 = 证书编号 `4PL2C7UG9F`(证书名里的一段,只会匹配到这一个名字)(团队 YHT8FN67G3,与 Debug 的 DEVELOPMENT_TEAM 同一张;钥匙串另有两张 Apple Development 证书供其他项目用,**不得删**,泛名会二义拒签,2026-12-08)(登录钥匙串,Xcode 已登录 Apple ID 免费签发,**一年有效期**)。两层理由,别混:①TCC/授权稳定锚定固定证书(自签也能做,但见②);②**守护进程 Launch Constraint 是硬墙**——macOS 26 对系统级后台程序校验签名里的开发者团队身份,自签与 ad-hoc 都没有,launchd 每次 15ms 拒 spawn(OS_REASON_CODESIGNING,11-22 统一日志定谳:BTM 批准一直为真,helper 从未跑起)。**换证书身份 = 系统视 Pulse 为陌生 app,一次性重弹 TCC 授权框(蓝牙/通知/音频捕获逐个允许)+ 助手重批一次**——已记档的一次性成本。找证书、查有效期、签名都走 `.kit/sign.sh`(各 Mac 项目共用),没有有效证书就停、**绝不静默回落 ad-hoc**;逃生 `PULSE_SIGNING_IDENTITY=-`(助手将无法运行)。Debug / 测试构建同证书(project.yml `CODE_SIGN_IDENTITY: Apple Development`,test-hang-cure/01,2026-11-19 拍板)——ad-hoc 每次全新构建都进 AMFI→syspolicyd 评估链,高负载下偶发「放行不来」= hosted 测试宿主 6 分钟挂死;苹果证书链系统信任不进该链。证书铸造/刷新:xcodebuild `build-for-testing -allowProvisioningUpdates`(Xcode 已登录 Apple ID,无头可完成),过期即重铸。守护进程必须**显式单独签**(`--deep` 不保证覆盖 LaunchDaemons 内裸可执行,helper-signing/01),且要在签 app **之前**签,否则 app 的封条是坏的。身份名改动静要脚本、本手册、证书三处一起换。
- **发版(GitHub Release,2026-12-15)**:`.github/workflows/release.yml`,**推 main 即发版**(骨架取自 NemoNotch,三处不同:按分支触发不按 tag / 版本号取 `project.yml` 的 `MARKETING_VERSION` / 只出 arm64)。步骤:① 在 `project.yml` 抬 `MARKETING_VERSION`(版本号单一出处,tag 与 release 都叫 `v<版本>`);② 合进 develop;③ `git push origin develop:main`(fast-forward,共享 checkout 不用切分支)。Actions 在 `xcode-27` 镜像上用 Xcode 27.2 出 `Pulse-<版本>-arm64.dmg`,进度看仓库 Actions 页。版本号没抬就推 main,流水线在构建前拒绝(同名 tag 已指向别的提交),不会悄悄覆盖旧 release 的附件;同一提交重跑放行。**发布包是 ad-hoc 签名**(与 NemoNotch 的 CI 口径一致),里面的特权助手起不来(Launch Constraint 要团队身份),只影响每进程能耗——自己装机仍走 build.sh。本地 Xcode 升级后同步改流水线的 Select Xcode 一步。改了打包步骤想先验证:`gh workflow run release.yml --ref develop` 只构建、DMG 进该次运行的 Artifacts,不发版(GitHub 规定手动触发要等 main 上有本流水线且跑过一次才可用)。

## 共用工具包 `.kit/`

- 签名、装机、提交检查和 AI 护栏来自 `macos-playbook/kit`,各 Mac 项目共用。不在这里手改,用那边的 `kit.sh sync` 更新。
- 装机走 `.kit/install-app.sh`;git 钩子仍是本仓自己的 `.githooks/`,只在 `pre-commit` 里调了 `.kit/secrets.sh`。
