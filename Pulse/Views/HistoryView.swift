import PulseCore
import SwiftUI

// MARK: - 历史页(工单 04):指标 × 时间范围 Canvas 走势

// 取数口径(表档/列/聚合/空段)全在 HistoryQueries.swift,本文件只消费
// HistorySeries——查询经 history.series 走引擎 actor(UI 线程零 SQL,
// spec User Story 10);UI 不单测,预览 + 真机验收(spec 既定)。

extension HistoryMetricKey {
    /// 药丸 tab 图标(视图层映射):CPU/内存/网络/磁盘与主窗口 tab 同符号,
    /// 系统负载取仪表盘——两者同为 CPU 蓝(accent 同源),靠符号区分身份
    /// (与工具栏"总览/CPU 同蓝不同符"同一手法)。
    var symbolName: String {
        switch self {
        case .systemLoad: "gauge.with.needle"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .network: "network"
        case .disk: "internaldrive"
        case .temperature: "thermometer.medium"
        case .gpu: "circle.hexagongrid.fill"
        case .energy: "bolt.fill"
        case .power: "bolt.fill"
        }
    }
}

extension HistoryBreakdown {
    /// 分项药丸与曲线强调色:功率单域取五路功率卡的域配色(`PowerDomain.tint`,
    /// 一个出处,p2-review/07),其余随所属指标。
    var tint: Color {
        powerDomain?.tint ?? metric.accent.accentColor
    }
}

extension HistorySeries {
    /// 曲线强调色:有分项随分项,否则随指标。
    var tint: Color {
        breakdown?.tint ?? metric.accent.accentColor
    }
}

/// 历史页:选指标(系统负载/CPU/内存/网络/磁盘)× 选范围(近 1 小时/24 小时/
/// 7 天/30 天)看走势,切换用与主窗口工具栏同一款药丸 tab(用户拍板
/// 2026-10-22:tab 是通用组件样式,`PillTabBar`)。app 未运行的时段曲线留缺
/// 不补零(User Story 8);网络/磁盘的记录列要等工单 06 接入,此前如实显示
/// "暂无数据"不伪造。
struct HistoryTabView: View {
    /// 历史模块:本页只读它(arch-clean/03,不持有整个 monitor)。
    let history: HistoryFeature
    /// 弹窗紧凑档(2026-10-20 起弹窗也有历史页):指标条未选中纯图标、
    /// 选中才展开文字,360pt 里放得下;曲线 160 高、卡 {rounded.card-compact} 12
    /// + {spacing.card-padding-compact} 12。
    var isCompact = false

    /// 选择态:页面本地会话态,默认系统负载 × 近 1 小时(最常用的排障起点)。
    @State private var metric: HistoryMetricKey = .systemLoad
    @State private var range: HistoryRange = .hour1
    /// 所选分项(p2-review/07):会话态不持久(与指标/范围同惯例);切主指标即清空
    /// → 回落该指标默认分项(温度 = CPU 均值、功率 = 合计)。
    @State private var breakdown: HistoryBreakdown?
    /// 当前曲线(nil = 尚未查到 / 库不可用):按占位处理,不区分原因(旁路语义)。
    @State private var series: HistorySeries?
    /// 置顶读数的时刻(alert-spike-route/02):定位请求带来的告警时刻;nil = 无置顶。
    /// 手动换指标即清除(置顶只属于定位请求那一次查看);换范围不清——该时刻仍
    /// 在窗内就继续显示,吸附序号随当前曲线现算。
    @State private var pinnedMoment: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 8 : 12) {
            // 指标条 = 工具栏同形态(未选中纯图标、选中才展开文字)+ 玻璃外裹:
            // 五项各有指标色与符号,与主窗口 tab 一眼同族。selection 用自组 Binding:
            // 手动换指标即清除置顶(alert-spike-route/02);定位路径直写 metric 不经这里。
            PillTabBar(
                HistoryMetricKey.allCases,
                selection: Binding(
                    get: { metric },
                    set: {
                        metric = $0
                        pinnedMoment = nil
                    }
                ),
                textVisibility: .selectedOnly,
                isGlassContainer: true
            ) { key in
                PillTabItem(title: key.title, symbol: key.symbolName, tint: key.accent.accentColor)
            }
            // 分项条(p2-review/07,用户拍板 2026-10-24 形态 (a)):只在有分项的
            // 指标出现,一次看一条线;文字恒显(短文案),各项取分项色,同样玻璃外裹。
            if let activeBreakdown {
                PillTabBar(
                    metric.breakdowns,
                    selection: Binding(get: { activeBreakdown }, set: { breakdown = $0 }),
                    isGlassContainer: true
                ) { item in
                    PillTabItem(title: item.title, tint: item.tint)
                }
            }
            // 范围条:文字恒显(四项短文案无宽度竞争),色调跟随所选指标/分项——
            // 与曲线同族,整页一个颜色故事;同样玻璃外裹。
            PillTabBar(HistoryRange.allCases, selection: $range, isGlassContainer: true) { span in
                PillTabItem(title: span.title, tint: tint)
            }

            chartCard

            // 口径脚注(GLOSSARY 双口径 / 占位语义的展示出口,工单 04 票面既定);
            // 有分项随分项口径。
            Text(activeBreakdown?.caption ?? metric.caption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        // 换指标/换范围即重查;驻留本页期间每分钟补一轮(分钟表一分钟长一行,
        // "近 1 小时"要能往前走)。查询在引擎 actor,取消即停,离页不空转。
        // 切主指标清空分项:查询键用生效分项(旧分项不属新指标即回落默认),
        // 清空前后键不变,不重复查询。
        .onChange(of: metric) { breakdown = nil }
        // 定位请求(alert-spike-route/02):进页时消费(task 起手;冷开窗 / 切 tab 后
        // 窗口已带请求),已在页上时随属性变化消费(广播落在历史页停留期间)。
        .task(id: QueryKey(metric: metric, breakdown: activeBreakdown, range: range)) {
            consumeFocusIfPending()
            await reload()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                await reload()
            }
        }
        .onChange(of: history.focusRequest) { _, request in
            guard request != nil else { return } // 被本页消费清空的那一拍不响应
            consumeFocusIfPending()
        }
    }

    /// 消费历史模块的定位请求并应用(alert-spike-route/02):切指标、清分项、范围
    /// 取能装下该时刻的最小档,并在曲线上置顶该时刻的读数。请求一次性,消费即清。
    private func consumeFocusIfPending() {
        guard let request = history.consumeFocusRequest() else { return }
        metric = request.metric
        breakdown = nil
        range = .minimal(containing: request.moment, now: Date())
        pinnedMoment = request.moment
    }

    /// 生效分项(无分项的指标为 nil;回落规则与查询层同一条)。
    private var activeBreakdown: HistoryBreakdown? {
        metric.resolvedBreakdown(breakdown)
    }

    /// 页面强调色:有分项随分项,否则随指标。
    private var tint: Color {
        activeBreakdown?.tint ?? metric.accent.accentColor
    }

    /// 重查当前选择(最新时刻取窗)。
    private func reload() async {
        series = await history.series(
            metric: metric, breakdown: activeBreakdown, range: range
        )
    }

    /// 曲线卡:统计行(仅非空桶)+ Canvas 走势 / "暂无数据"占位。
    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let series, let stats = series.statistics() {
                HStack(alignment: .firstTextBaseline, spacing: 20) {
                    statPoint("均值", metric.statisticText(stats.average))
                    statPoint("峰值", metric.statisticText(stats.peak))
                    Spacer()
                    Text(coverageText(series))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            if let series, !series.isEmpty {
                HistoryCurveView(series: series, pinnedMoment: pinnedMoment)
                    .frame(height: isCompact ? 160 : 220)
            } else {
                emptyState
            }
        }
        .cardShell(compact: isCompact)
    }

    /// 统计点(与指标卡统计行同族:小标签 + 圆体数字)。
    private func statPoint(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }

    /// 数据覆盖(诚实计数):有数据的桶 / 网格总桶数。
    private func coverageText(_ series: HistorySeries) -> String {
        let total = series.values.count
        let filled = series.filledCount
        return filled == total ? "全程有记录" : "\(filled)/\(total) 桶有记录"
    }

    /// 暂无数据占位:原因随指标如实说明——网络/磁盘是记录未接入(工单 06),
    /// 其余是所选时段 Pulse 未运行(留空不补零)。
    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: IconSize.emptyState, weight: .light))
                .foregroundStyle(.tertiary)
            Text("暂无数据")
                .font(.system(size: 14.5))
                .foregroundStyle(.tertiary)
            Text(emptyDetail)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, isCompact ? 32 : 64)
    }

    private var emptyDetail: String {
        switch metric {
        case .network, .disk:
            return "该时段无吞吐记录(Pulse 未运行或网络/磁盘读数缺席)——历史留空,不补零"
        case .temperature, .gpu, .power, .energy:
            return "该时段传感器读数缺席,或 Pulse 未运行——历史留空,不补零"
        case .systemLoad, .cpu, .memory:
            return "所选时间段内 Pulse 未运行——历史留空,不补零"
        }
    }
}

/// 查询键:task(id:) 的重启条件(换指标、分项或范围)。
private struct QueryKey: Equatable {
    let metric: HistoryMetricKey
    let breakdown: HistoryBreakdown?
    let range: HistoryRange
}

// MARK: - 历史曲线(Canvas)

/// 历史曲线:固定桶网格上的折线,空桶断线、段间不跨缺连线(留缺不补零,
/// spec User Story 8;分段口径与 HistorySeries.segments 同源)。样式与
/// StripChartView 同族——同一份 MetricAccent 强调色令牌、同一 9% 轨道底、
/// 圆角画法;无轴无标签,数值由统计行文字承载(P0.6 同决策)。
/// 归一化:系统负载固定 0–100 语义域(菜单栏同口径),其余按窗口内最大值。
/// 悬停读数(history-hover/01):竖线贴**吸附点**(空桶吸最近非空点,全空不出)
/// 横贯曲线区,浮层报「时刻 · 数值」——智能体页热力墙同配方(坐标反算 +
/// overlay + ChartHoverGeometry;竖线贴点不贴光标,agent-tab/07 同语义)。
/// 置顶读数(alert-spike-route/02):定位请求钉住告警时刻的常驻读数,竖线与浮层
/// 同悬停样式;悬停优先,指针移开后置顶读数回来。
struct HistoryCurveView: View {
    let series: HistorySeries
    /// 置顶读数的时刻(alert-spike-route/02;nil = 无置顶)。吸附规则(时刻 →
    /// 桶序号 → 向早)在 HistoryCurveHover.pinnedBucketIndex,纯函数单测钉死。
    var pinnedMoment: Date?

    /// 折线上下的留白(线不贴轨道边)。
    private static let verticalInset: CGFloat = 8
    private static let lineWidth: CGFloat = 2

    /// 吸附点序号(nil = 未悬停或全空)。清空机制 = 指针离开触发 .ended(切药丸
    /// 时鼠标必在曲线外)+ 下面的越界/空桶守卫兜底——父级同位置替换 series 不改
    /// 视图 identity,@State 并不重置(评审 P3 修正注释失实)。
    @State private var hoverIndex: Int?
    @State private var plotSize: CGSize = .zero
    @State private var tooltipSize: CGSize = .zero

    /// 置顶桶序号(nil = 无置顶时刻 / 时刻不在窗内 / 之前没有有数桶):随当前
    /// 曲线现算——换范围后该时刻仍在窗内就继续显示,离窗自然消失。
    private var pinnedIndex: Int? {
        guard let pinnedMoment else { return nil }
        return HistoryCurveHover.pinnedBucketIndex(
            momentSeconds: Int(pinnedMoment.timeIntervalSince1970),
            startSeconds: series.startSeconds,
            bucketSeconds: series.bucketSeconds,
            values: series.values
        )
    }

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        // 轨道:强调色 9%(与 StripChartView 的 §1.1 color-mix 口径一致)。
        .background(
            series.tint.opacity(0.09),
            in: .rect(cornerRadius: 8)
        )
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { newValue in
            if abs(newValue.width - plotSize.width) > 0.5
                || abs(newValue.height - plotSize.height) > 0.5 {
                plotSize = newValue
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location):
                let raw = HistoryCurveHover.bucketIndex(
                    atX: location.x, width: plotSize.width, count: series.values.count
                )
                let next = HistoryCurveHover.nearestFilled(anchor: raw, values: series.values)
                if next != hoverIndex {
                    hoverIndex = next
                }
            case .ended:
                hoverIndex = nil
            }
        }
        .overlay(alignment: .topLeading) {
            // 序列换新后的残留态安静收起(评审 P2):越界(切范围桶数变短,
            // 下标越界直接崩)与空桶(轮询滑窗后同一 index 对上未落库的新末端桶)
            // 都不出浮层——空桶若显示会伪造「0 读数」,0 是真读数不许编。
            // 置顶读数(alert-spike-route/02):悬停让位(悬停读数优先),指针移开
            // 后回来;pinnedBucketIndex 契约只回有数桶,守卫照悬停同式防御。
            if let hoverIndex, series.values.indices.contains(hoverIndex),
               series.values[hoverIndex] != nil {
                hoverOverlay(hoverIndex)
            } else if let pinnedIndex,
                      series.values.indices.contains(pinnedIndex),
                      series.values[pinnedIndex] != nil {
                hoverOverlay(pinnedIndex)
            }
        }
        .accessibilityHidden(true) // 数值信息由统计行的文字承载
    }

    // MARK: - 悬停读数

    /// 竖线 + 浮层(不参与命中);锚点 = 吸附点小矩形,定位走钳位翻面公式。
    private func hoverOverlay(_ index: Int) -> some View {
        let value = series.values[index] ?? 0
        let center = point(index, value, in: plotSize, normalizer: normalizer)
        let anchor = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
        let origin = ChartHoverGeometry.tooltipOrigin(
            anchor: anchor, size: tooltipSize, bounds: plotSize, gap: 6
        )
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(series.tint.opacity(0.7))
                .frame(width: 1, height: max(plotSize.height, 0))
                .position(x: center.x, y: plotSize.height / 2)
            AgentChartTooltip(
                title: hoverTimeText(index),
                value: series.metric.statisticText(value),
                swatch: series.tint
            )
            .onGeometryChange(for: CGSize.self) { $0.size } action: { tooltipSize = $0 }
            .opacity(tooltipSize == .zero ? 0 : 1)
            .offset(x: origin.x, y: origin.y)
        }
        .allowsHitTesting(false)
    }

    /// 吸附桶的时刻:桶结束时刻(序列锚推算,不用悬停瞬间的钟——轮询间隙
    /// 不漂移);桶宽 ≥1 小时报到小时,否则到分钟。
    private func hoverTimeText(_ index: Int) -> String {
        let end = Date(
            timeIntervalSince1970: TimeInterval(series.startSeconds + (index + 1) * series.bucketSeconds)
        )
        let formatter = series.bucketSeconds >= 3600 ? Self.hourFormatter : Self.minuteFormatter
        return formatter.string(from: end)
    }

    /// 悬停时刻两档格式化(评审 P3 缓存):DateFormatter 已知贵,吸附横移每帧
    /// 调用,静态两枚常驻。
    private static let minuteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private static let hourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M月d日 HH时"
        return formatter
    }()

    // MARK: - 绘制(悬停与绘制共用同一映射,单一出处)

    /// 归一化基准:系统负载固定 0–100 语义域,其余按窗口内最大值(不小于 1)。
    private var normalizer: Double {
        let filled = series.values.compactMap(\.self)
        return series.metric == .systemLoad ? 100.0 : max(filled.max() ?? 0, 1)
    }

    /// 桶值 → 点坐标:桶中心取 x(首尾桶的半桶让出边缘,窗界读数不裁半)。
    private func point(_ index: Int, _ value: Double, in size: CGSize, normalizer: Double) -> CGPoint {
        let count = series.values.count
        let fraction = CGFloat(min(max(value / normalizer, 0), 1))
        let drawableHeight = size.height - Self.verticalInset * 2
        return CGPoint(
            x: (CGFloat(index) + 0.5) * size.width / CGFloat(count),
            y: Self.verticalInset + (1 - fraction) * drawableHeight
        )
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let count = series.values.count
        guard count > 1 else { return }
        let tint = series.tint
        var run: [(index: Int, value: Double)] = []

        func flush() {
            defer { run.removeAll(keepingCapacity: true) }
            guard let first = run.first else { return }
            if run.count == 1 {
                // 单点段:圆头线在此退化为零长路径,显式落一个点。
                let center = point(first.index, first.value, in: size, normalizer: normalizer)
                let radius = Self.lineWidth / 2
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - radius, y: center.y - radius,
                        width: Self.lineWidth, height: Self.lineWidth
                    )),
                    with: .color(tint)
                )
                return
            }
            var path = Path()
            path.move(to: point(first.index, first.value, in: size, normalizer: normalizer))
            for (index, value) in run.dropFirst() {
                path.addLine(to: point(index, value, in: size, normalizer: normalizer))
            }
            context.stroke(
                path,
                with: .color(tint),
                style: StrokeStyle(
                    lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round
                )
            )
        }

        for (index, value) in series.values.enumerated() {
            if let value {
                run.append((index, value))
            } else {
                flush() // 缺口:当前段收笔,下一段另起(不跨缺连线)
            }
        }
        flush()
    }
}

// MARK: - 预览(内存库夹具,spec 测试决策:UI 以预览 + 真机验收)

#Preview("历史页:分钟 3 小时(带缺口)+ 小时 3 天") {
    // 预览夹具:失败即崩是期望行为
    // swiftlint:disable:next force_try
    let queue = try! HistoryDatabase.openInMemory()
    let now = Int(Date().timeIntervalSince1970)
    let hourStart = now / 3600 * 3600
    // swiftlint:disable:next force_try
    try! queue.write { db in
        // 分钟表:最近 3 小时,每 17 分钟缺一行(app 未运行的时段示意);
        // 系统负载锯齿 + 两个组(CPU 求和口径、内存合计口径都有形)。
        for minute in 0 ..< 180 where minute % 17 != 0 {
            let ts = hourStart - (180 - minute) * 60
            let load = 18.0 + Double((minute * 37) % 64)
            // 传感器趋势列(p2-review/07 分项预览):温度均值/最热、五路功率各路。
            let wave = Double((minute * 23) % 40) / 10
            try db.execute(
                sql: """
                INSERT INTO system_min
                    (ts, load_avg, load_max, temp_avg, temp_max,
                     pow_cpu, pow_gpu, pow_ane, pow_ram, pow_soc)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    ts, load, load, 42 + wave * 2, 58 + wave * 5,
                    2 + wave, 0.8 + wave / 2, minute % 3 == 0 ? 0.4 : nil, 0.3, 0.6,
                ]
            )
            try db.execute(
                sql: """
                INSERT INTO sample_min (ts, group_id, cpu_avg, cpu_max, mem_max, procs)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [ts, "app:Zed", load * 0.6, load, 1_400_000_000, 3]
            )
            try db.execute(
                sql: """
                INSERT INTO sample_min (ts, group_id, cpu_avg, cpu_max, mem_max, procs)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [ts, "app:Chrome", 22, 22, 900_000_000, 21]
            )
        }
        // 小时表:最近 3 天,留两小时缺口(远期趋势形态)。
        for hour in 0 ..< 72 where hour % 29 != 0 {
            let ts = hourStart - (72 - hour) * 3600
            let load = 30.0 + Double((hour * 53) % 45)
            try db.execute(
                sql: "INSERT INTO system_hour (ts, load_avg, load_max) VALUES (?, ?, ?)",
                arguments: [ts, load, load]
            )
        }
    }
    let monitor = SystemMonitor.preview(historyEngine: HistoryEngine(database: queue))
    return HistoryTabView(history: monitor.features.history)
        .padding(24)
        .frame(width: 680)
        .containerBackground(Surface.window, for: .window)
}
