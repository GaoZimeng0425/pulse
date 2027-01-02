# 12: 手机上看到 Claude 正在做什么(状态钩子)

Status: ready-for-human(代码完成,开关默认关,待用户打开后验收)

**起因:** 对照 phonebox 后用户认可"只接状态类钩子"(2027-01-02)。不做手机批准与回复:副屏只读。

**What to build:** 通用 → 副屏 里的开关,装 / 卸 `~/.claude/settings.json` 的钩子;钩子脚本只写一个状态词到本机文件;快照的会话带 `activity`,权限请求时状态算"等你"。

**验收:** 打开开关后新开一个 Claude 会话:读文件 / 跑测试时手机上的词跟着变;弹权限框时首页整屏提醒;关掉开关后 settings.json 里不再有 `claude-activity-hook.sh`。
