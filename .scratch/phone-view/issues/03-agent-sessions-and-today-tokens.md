# 03: 副屏显示 agent 会话状态与今天的 token 用量

Status: ready-for-agent
Blocked by: 02

**What to build:** 快照与网页加两块。
- 每个 Claude / ZCode 会话:项目名、状态;Claude 附上下文占用;同项目多会话用会话名区分,无名用启动时间。
- **快照里不得出现指令内容**(如 `lastUserPrompt`),用测试钉住。
- 今天的 token 用量:账本口径、实际值(GLOSSARY.md「智能体账本」)。
- 先查清现有会话读取在智能体 tab 不可见时是否仍在跑;手机取数不得为此另起一套采集,需要提高读取频率时先问用户。

**验收:** Mac 上起一个会话,副屏出现并随状态变化;今日用量与智能体 tab 一致。
