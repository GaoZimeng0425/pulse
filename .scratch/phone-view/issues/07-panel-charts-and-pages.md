# 07: 副屏改版——仪表、走势、分页

Status: ready-for-human(代码完成,待真机验收)

**起因:** 用户看过第一版截图后认为太简陋,以 phonebox 为参照。用户 2027-01-02 认可:左右滑动多页,首页仪表盘 / 次页走势 / 三页 agent,代码另保留原有的 CPU、内存排行为第四页。仍然只读。

**What to build:** 快照加仪表读数、最近 10 分钟走势、近 14 天每日 token;页面见 `android/app/src/main/assets/panel.html`。不提高 Mac 的任何采样频率(GPU / 温度 / 功耗在弹窗关着时 30s 一次)。

**验收:** 两台设备上能滑动四页,数值与 Mac 一致。版面交给用户看。

设计稿与选择记录:`../design-demos/`。
