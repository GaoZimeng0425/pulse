# 10: 总览与智能体页照 Mac 的卡片和图表画(ECharts)

Status: ready-for-human(代码完成,待用户看样张与真机)

**起因:** 用户嫌间距和柱状图做得差,要求参照 Pulse 本身,同意引入 ECharts(2027-01-02)。

**What to build:** 总览直接转发 Mac 的 `MetricCardModel`(说明 / 大数字 / 状态标签 / 三列指标 / 44 根细柱);智能体页 = 数字卡 + 分来源走势(日期、刻度、点按读数)。ECharts 6.1.0 放在 `android/app/src/main/assets/vendor/`(Apache-2.0,带 LICENSE 与 NOTICE)。卡间距与内边距取 DESIGN.md 的 16。

**未做:** CPU / 内存 / 耗电 / 项目四页,等用户看过前两页再改。
