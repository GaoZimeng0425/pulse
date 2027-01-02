# 01: Mac 打开开关后,带令牌能读到 CPU / 内存快照

Status: ready-for-agent

**What to build:** 打通 Mac 这一端(spec「结构」「约束」)。
- remote-link 以 submodule 引入,接进 `project.yml` / PulseCore 依赖。
- PulseCore:快照 DTO(带协议版本号)、编码、组装(整机 CPU 负载、按组 CPU% 排行含孤儿标记、整机内存、按组内存排行)。先写测试。
- app target:实现 `ListenerFactory` 与唯一的读接口,每个请求过 `Gate`;设置里开关(默认关,旁边写明局域网明文)、配对二维码、重新生成令牌。
- 默认端口在本票选定,避开 RemoteSync 的 57290。
- 取数不改变采样节奏。

写设置界面前先读 `DESIGN.md`;要新增样式先问用户。

**验收:** 开关关着时端口没人听;打开后 `curl --max-time 10` 带令牌拿到快照,不带令牌被拒;重新生成令牌后旧令牌被拒。
