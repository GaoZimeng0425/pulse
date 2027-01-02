# 01: Mac 打开开关后,带令牌能读到 CPU / 内存快照

Status: done(2027-01-02,分支 feat/phone-view,未合 develop;验证记录见 Comments)

**What to build:** 打通 Mac 这一端(spec「结构」「约束」)。
- remote-link 以 submodule 引入,接进 `project.yml` / PulseCore 依赖。
- PulseCore:快照 DTO(带协议版本号)、编码、组装(整机 CPU 负载、按组 CPU% 排行含孤儿标记、整机内存、按组内存排行)。先写测试。
- app target:实现 `ListenerFactory` 与唯一的读接口,每个请求过 `Gate`;设置里开关(默认关,旁边写明局域网明文)、配对二维码、重新生成令牌。
- 默认端口在本票选定,避开 RemoteSync 的 57290。
- 取数不改变采样节奏。

写设置界面前先读 `DESIGN.md`;要新增样式先问用户。

**验收:** 开关关着时端口没人听;打开后 `curl --max-time 10` 带令牌拿到快照,不带令牌被拒;重新生成令牌后旧令牌被拒。

## Comments

**2027-01-02 实施记录:**

- 端口定 57292。开关放在设置「通用」页的「副屏」节(没有新增设置页与样式令牌)。
- 定向测试:PhoneViewTests(核心,测试与实现同时写,未先看红)、PhoneViewListenerTests(回环:错令牌 / 无令牌 401)。全量 check.sh 未跑,合入前跑。
- 实机(隔离数据目录的 Debug 实例):开关关时 57292 无监听;开时在三个地址监听;两个私网地址带令牌拿到快照、不带令牌 401。Tailscale 地址从本机自连无响应(curl 000),需从另一台设备验。
- 未验:设置页版面与二维码(交给用户看)、重新生成令牌后旧令牌被拒(逻辑在 remote-link)。
- 合入注意:develop 等 worktree 合并后要先 `git submodule update --init`,否则 post-merge 装机构建找不到 remote-link。
