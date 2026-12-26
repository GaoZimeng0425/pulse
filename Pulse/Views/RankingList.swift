import AppKit
import PulseCore
import SwiftUI

// MARK: - 排行列表通用组件(2026-10-20 用户拍板:各 tab 的排序列表一个样)

//
// 组排行(当前最忙,可展开 / 可结束)与模块排行(能耗影响 / 读写最多 / 每进程流量,
// 只读)共用同一张卡与同一行配方:卡内标题(12 semibold,所在页指标色)→ 表头
// (应用 | 指标名)→ 行 → 可选注脚;空态在卡内。行尾恒留一列(组排行放结束按钮与
// 展开箭头,模块排行留空),所有排行的 meter 与数值落在同一条竖线上。
// 卡形态:full = {rounded.card} 18 + {spacing.card-padding} 16;compact(弹窗)=
// {rounded.card-compact} 12 + {spacing.card-padding-compact} 12。

/// 数值列口径:同一张卡内各行同宽(竖线对齐),不同卡按自己的读数量宽。
enum RankingValueColumn: CustomStringConvertible {
    /// 组排行:CPU%(十余核满载 4 位)/ 内存。
    case standard
    /// 模块排行:速率与 CPU 时间(最宽 "999.9 MB/s")。
    case rate

    /// 量宽样本:各口径现实最宽读数。
    var widestReadings: [String] {
        switch self {
        case .standard: ["9999%", "99.9 GB", "999 MB"]
        case .rate: ["999.9 MB/s"]
        }
    }

    var description: String {
        switch self {
        case .standard: "标准"
        case .rate: "速率"
        }
    }
}

/// 行配方的度量(两档):卡、行、表头三处共用,改一处即全部对齐。
/// 共享值(字号 / 图标 / meter / 内距)一律出自 `RowMetrics`(ui-unify/01 全 app
/// 行两档制单一出处),这里只留排行专属参数(行尾列 / 数值列口径 / 弹窗收紧间距)。
enum RankingListMetrics {
    /// 行尾列宽 = 结束按钮 + 间距 + 展开箭头 10;模块排行留同宽空列。
    /// 全尺寸 18 + 2 + 10;弹窗 14 + 0 + 10(2026-10-30 用户拍板:右侧图标收紧)。
    static func trailingWidth(compact: Bool) -> CGFloat {
        compact ? 24 : 30
    }

    /// 行尾结束按钮的点击框边长(图标字号不变,只收紧留白)。
    static func endButtonSize(compact: Bool) -> CGFloat {
        compact ? 14 : 18
    }

    static func trailingControlSpacing(compact: Bool) -> CGFloat {
        compact ? 0 : 2
    }

    /// 行内水平内距(表头与之对齐)。
    static func rowInset(compact: Bool) -> CGFloat {
        RowMetrics.rowInset(compact: compact)
    }

    static func spacing(compact: Bool) -> CGFloat {
        RowMetrics.spacing(compact: compact)
    }

    /// 名称区 → meter 的最小间距:弹窗 4(2026-10-30 用户拍板 meter 左右收紧)。
    static func meterLeadingGap(compact: Bool) -> CGFloat {
        compact ? 4 : 8
    }

    /// meter → 数值、数值 → 行尾列的间距:弹窗收紧到 4(2026-10-30 用户拍板),
    /// 全尺寸沿用通用间距。
    static func valueSpacing(compact: Bool) -> CGFloat {
        compact ? 4 : spacing(compact: false)
    }

    static func iconSize(compact: Bool) -> CGFloat {
        RowMetrics.iconSize(compact: compact)
    }

    static func meterWidth(compact: Bool) -> CGFloat {
        RowMetrics.meterWidth(compact: compact)
    }

    /// 名称字号:层级靠字重(名称 medium / 数值 semibold),不靠半号字
    /// (ui-unify/01;弹窗 12.5→12、全尺寸 13→14.5 升舒适档)。
    static func nameFontSize(compact: Bool) -> CGFloat {
        RowMetrics.nameFontSize(compact: compact)
    }

    /// 数值字号(弹窗 11.5→12:紧凑档层级同样只靠字重;全尺寸 13→14.5)。
    static func valueFontSize(compact: Bool) -> CGFloat {
        RowMetrics.valueFontSize(compact: compact)
    }

    /// 数值列**定宽**:按该口径最宽现实读数以实际绘制字体量宽 + 2pt 余量。曾是最小宽度
    /// 64 / 48,速率文案逐行撑宽、把 meter 与名称区推得每行不同(2026-10-20 用户反馈);
    /// 定宽后同卡各行同一竖线。组排行曾与速率排行共用 "999.9 MB/s" 宽,CPU 读数短、
    /// 右对齐后 meter 与数字隔一大截、名称区被挤窄(2026-10-30 用户反馈)→ 分两口径。
    static func valueWidth(compact: Bool, column: RankingValueColumn = .rate) -> CGFloat {
        switch (column, compact) {
        case (.standard, true): compactStandardWidth
        case (.standard, false): regularStandardWidth
        case (.rate, true): compactRateWidth
        case (.rate, false): regularRateWidth
        }
    }

    private static let regularStandardWidth = measuredValueWidth(compact: false, column: .standard)
    private static let compactStandardWidth = measuredValueWidth(compact: true, column: .standard)
    private static let regularRateWidth = measuredValueWidth(compact: false, column: .rate)
    private static let compactRateWidth = measuredValueWidth(compact: true, column: .rate)

    private static func measuredValueWidth(compact: Bool, column: RankingValueColumn) -> CGFloat {
        measuredReadingsWidth(column.widestReadings, fontSize: valueFontSize(compact: compact), weight: .semibold)
    }
}

/// 空态文案:标题一句 + 可选说明 + 可选动作(卡内由 CardEmptyState 绘制)。
/// 动作 = 授权型能力卡的「去开启 / 去系统设置」出口(battery-energy/01 起支持,
/// 与蓝牙卡同一家规:前置条件不在本 app 内完成的空态,必须给用户一条出路,
/// 不留「猜为什么空」的死空态)。
struct RankingEmptyMessage {
    let title: String
    var detail: String?
    var actionTitle: String?
    var action: (() -> Void)?
}

/// 排行卡外壳:标题 / 表头 / 行 / 截断末行 / 注脚 / 空态。行内容由调用方给(RankingListRow)。
struct RankingListCard<Rows: View>: View {
    let title: String
    /// 标题色 = 所在页的指标色。
    let accent: Color
    /// 表头右列的指标名("CPU" / "内存" / "CPU 时间" / "读写" / "流量")。
    let valueLabel: String
    var isCompact = false
    let isEmpty: Bool
    let emptyMessage: RankingEmptyMessage
    /// 卡底注脚(数据节拍等);nil 不画。
    var footnote: String?
    /// 截断末行(ranking-limit/01):行已由调用方按 `RankingOverflow` 截过,这里只画末行;nil 不画。
    var overflow: RankingOverflowRowModel?
    @ViewBuilder let rows: () -> Rows
    @Environment(\.rankingRowsInList) private var rowsInList

    var body: some View {
        if rowsInList {
            listSlices
        } else {
            // 惰性栈(popover-appkit/10):排行常有上百行,普通 VStack 全部建出,弹窗开期
            // 悬停命中检测 / 滚动 / 每秒刷新都按全部行付费(鼠标移动 ~33%、滚动 ~41%);
            // 惰性后只建视口内的行(→ ~7% / ~25%)。外层滚动区同为 LazyVStack 才生效。
            LazyVStack(alignment: .leading, spacing: 2) {
                header
                if !isEmpty {
                    rows()
                    if let overflow {
                        RankingOverflowRow(model: overflow, isCompact: isCompact)
                    }
                }
                RankingListFootnote(text: footnote)
            }
            .cardShell(compact: isCompact)
        }
    }

    /// 弹窗 List 形态(popover-list):卡拆成「卡头 / 每行 / 卡尾」三段各占一个 List 行,
    /// 系统表格只建可见行、滚动时平移已画好的行。三段即 `RankingListSlices`,原生列表
    /// (native-list)也用同一套。
    @ViewBuilder
    private var listSlices: some View {
        RankingListSlices.Header(content: header, isCompact: isCompact)
            .listRowInsets(EdgeInsets())
        if !isEmpty {
            rows()
                .rankingRowSlice(compact: isCompact)
                .listRowInsets(EdgeInsets())
            if let overflow {
                RankingOverflowRow(model: overflow, isCompact: isCompact)
                    .rankingRowSlice(compact: isCompact)
                    .listRowInsets(EdgeInsets())
            }
        }
        RankingListSlices.Footer(footnote: footnote, isCompact: isCompact)
            .listRowInsets(EdgeInsets())
    }

    private var header: RankingListHeader {
        RankingListHeader(
            title: title, accent: accent, valueLabel: valueLabel,
            isCompact: isCompact, isEmpty: isEmpty, emptyMessage: emptyMessage
        )
    }
}

/// 排行卡头:标题 + 表头(空态时换成卡内空态)。
struct RankingListHeader: View {
    let title: String
    let accent: Color
    let valueLabel: String
    let isCompact: Bool
    let isEmpty: Bool
    let emptyMessage: RankingEmptyMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .padding(.bottom, 6)
            if isEmpty {
                CardEmptyState(
                    title: emptyMessage.title,
                    detail: emptyMessage.detail,
                    actionTitle: emptyMessage.actionTitle,
                    action: emptyMessage.action
                )
            } else {
                columnHeader
            }
        }
    }

    /// 表头右列对齐数值列右缘(越过行尾列)。
    private var columnHeader: some View {
        HStack {
            Text("应用")
            Spacer()
            Text(valueLabel)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.tertiary)
        .padding(.leading, RankingListMetrics.rowInset(compact: isCompact))
        .padding(
            .trailing,
            RankingListMetrics.rowInset(compact: isCompact) + RankingListMetrics.valueSpacing(compact: isCompact)
                + RankingListMetrics.trailingWidth(compact: isCompact)
        )
        .padding(.bottom, 2)
    }
}

/// 排行卡底注脚(数据节拍等);nil 不画。
struct RankingListFootnote: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .padding(.top, 6)
        }
    }
}

/// 排行卡切段(popover-list / native-list):一张卡拆成「卡头 / 每行 / 卡尾」各占
/// 列表的一行,底色按段 `cardSlice` 切开(卡头上圆角、卡尾下圆角、中段直角),拼起来
/// 与整卡一致。卡外 8pt 间距 = 首尾段底色外各留 4 透明边(macOS List 的
/// listRowInsets 上下都取 top 值、bottom 被忽略,离屏探针实测;原生列表无行内距)。
enum RankingListSlices {
    struct Header: View {
        let content: RankingListHeader
        let isCompact: Bool
        /// 卡外间距的一半(弹窗卡间距 8 → 4;主窗口 16 → 8,main-window-native-list)。
        var outerGap: CGFloat = 4

        var body: some View {
            content
                .padding([.top, .horizontal], CardMetrics.padding(compact: isCompact))
                .padding(.bottom, 2)
                .cardSlice(.top, compact: isCompact)
                .padding(.top, outerGap)
        }
    }

    struct Footer: View {
        let footnote: String?
        let isCompact: Bool
        var outerGap: CGFloat = 4

        var body: some View {
            // 无注脚时卡尾只剩下内距(VStack 包住,空内容也要占出这一段)。
            VStack(alignment: .leading, spacing: 0) { RankingListFootnote(text: footnote) }
                .padding([.bottom, .horizontal], CardMetrics.padding(compact: isCompact))
                .cardSlice(.bottom, compact: isCompact)
                .padding(.bottom, outerGap)
        }
    }
}

extension View {
    /// 排行中段一行:卡内水平内距 + 行距 2 + 直角卡底色。
    func rankingRowSlice(compact: Bool) -> some View {
        padding(.horizontal, CardMetrics.padding(compact: compact))
            .padding(.bottom, 2)
            .cardSlice(.middle, compact: compact)
    }
}

/// 名字后的灰色说明芯片的文案(agent-lineage-badge/02):`RankingListRow.nameChip`。
struct RankingNameChip: Equatable {
    let text: String
    let help: String
}

/// 排行行:图标 + 名称(可挂徽章)/ 副文 | meter + 数值 | 行尾列(恒占位)。
/// 只管排版;点击 / 悬停 / 右键等交互由调用方包在外面。
struct RankingListRow<Badge: View, Trailing: View>: View {
    let name: String
    let subtitle: String
    let bundlePath: String?
    /// 非 App 行的类别瓦片(符号 + 底色)。
    let tileSymbol: String
    let tileColor: Color
    let meterFraction: Double
    let tint: Color
    let valueText: String
    /// 数值高负载警示:state-negative 红字(2026-10-26 圈红取代"高负载"文字 chip;
    /// 2026-10-30 用户拍板去圈只留红字,最忙进程名改挂名称后 chip)。
    /// 仅 CPU 口径的组行会传 true(内存值不背 CPU 警示)。
    var alertsHighLoad = false
    /// 数值列口径:组排行传 .standard(读数短,列窄);模块排行默认 .rate。
    var valueColumn = RankingValueColumn.rate
    var isCompact = false
    /// 名字后的灰色说明芯片(agent-lineage-badge/02:项目行的「由哪个助手拉起」)。nil = 不画;
    /// 只读的模块排行不传。
    var nameChip: RankingNameChip?
    @ViewBuilder let badge: () -> Badge
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: RankingListMetrics.spacing(compact: isCompact)) {
            icon
                .frame(width: iconSize, height: iconSize)
            // 名称区吃满剩余宽度,meter 贴右;二者之间只留 meterLeadingGap(外层通用间距
            // 只管图标→名称,否则名称→meter 会叠两份间距)。
            HStack(spacing: RankingListMetrics.meterLeadingGap(compact: isCompact)) {
                nameColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
                valueColumnView
            }
        }
        .padding(.horizontal, RankingListMetrics.rowInset(compact: isCompact))
        .padding(.vertical, RowMetrics.rowVerticalPadding(compact: isCompact))
    }

    private var nameColumn: some View {
        VStack(alignment: .leading, spacing: 1) {
            // 徽章靠名称区最右(贴 meter),不跟在名称尾巴后随名长漂移;名称吃剩余宽度、
            // 尾部省略(开头是项目 / App 名,最该留;2026-10-30 用户拍板)。
            // 例外是 `nameChip`:它说的是「这一行是谁的」,要跟名字读成一句话,所以紧跟名字
            // (agent-lineage-badge/02,用户 2026-12-26 看示意图拍板);名字长时名字先省略,
            // 芯片取理想宽度不被压缩。
            HStack(spacing: 4) {
                Text(name)
                    .font(.system(size: RankingListMetrics.nameFontSize(compact: isCompact), weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let nameChip {
                    ChipView(text: nameChip.text, tint: Surface.inkTertiary, profile: .inline, help: nameChip.help)
                }
                Spacer(minLength: 0)
                badge()
            }
            Text(subtitle)
                .font(.system(size: RowMetrics.subFontSize(compact: isCompact)))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var valueColumnView: some View {
        HStack(spacing: RankingListMetrics.valueSpacing(compact: isCompact)) {
            MeterBar(fraction: meterFraction, tint: tint)
                .frame(width: RankingListMetrics.meterWidth(compact: isCompact))
            Text(valueText)
                .font(.system(size: RankingListMetrics.valueFontSize(compact: isCompact), weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(alertsHighLoad ? Surface.negative : .primary)
                .frame(
                    width: RankingListMetrics.valueWidth(compact: isCompact, column: valueColumn),
                    alignment: .trailing
                )
            trailing()
                .frame(width: RankingListMetrics.trailingWidth(compact: isCompact), alignment: .trailing)
        }
    }

    private var iconSize: CGFloat {
        RankingListMetrics.iconSize(compact: isCompact)
    }

    /// App 行取真实应用图标;其余取类别瓦片(外壳底色 + 白符号)。
    @ViewBuilder
    private var icon: some View {
        if let bundlePath {
            Image(nsImage: AppIconCache.icon(forBundle: bundlePath, pointSize: iconSize))
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            CategoryIconTile(symbolName: tileSymbol, color: tileColor, size: iconSize)
        }
    }
}

extension RankingListRow where Badge == EmptyView, Trailing == EmptyView {
    /// 只读行(模块排行):无徽章,行尾列留空占位。
    init(
        name: String,
        subtitle: String,
        bundlePath: String?,
        tileSymbol: String,
        tileColor: Color,
        meterFraction: Double,
        tint: Color,
        valueText: String,
        isCompact: Bool = false
    ) {
        self.init(
            name: name, subtitle: subtitle, bundlePath: bundlePath,
            tileSymbol: tileSymbol, tileColor: tileColor,
            meterFraction: meterFraction, tint: tint, valueText: valueText,
            isCompact: isCompact,
            badge: { EmptyView() },
            trailing: { EmptyView() }
        )
    }
}

// MARK: - 应用图标缓存(arch-review-2026-10-18/04;resident-cost/01 3c 预栅格化)

/// 应用图标按(bundle 路径, 显示点尺寸)缓存并**预栅格化**:排行行与环形图例每次重绘
/// 都要图标,`NSWorkspace.icon` 的原图带多档大尺寸表示,直接绘制每次都要把大图缩到
/// 16–22pt(真机探针 ~118µs/次;LaunchServices 查询另付 0.7–2.5ms/miss)——主窗口
/// 开着时是采样里的显眼热点。取图后按显示尺寸(点 × 屏幕缩放)栅格化成小位图
/// (~135µs 一次),此后每次绘制 ~8µs(15 倍);首次解码 ~3ms 一次性。图标在进程
/// 生命期内几乎不变;NSCache 在内存吃紧时自行回收。栅格化失败退回原图,行为同改前。
@MainActor
enum AppIconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(forBundle path: String, pointSize: CGFloat) -> NSImage {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let key = "\(path)@\(Int((pointSize * scale).rounded()))" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let source = NSWorkspace.shared.icon(forFile: path)
        let icon = rasterized(source: source, pointSize: pointSize, scale: scale) ?? source
        cache.setObject(icon, forKey: key)
        return icon
    }

    /// 按显示尺寸栅格化:像素 = 点 × 屏幕缩放(位图 rep 先设点尺寸再建上下文,
    /// CTM 才按缩放折算);高质量插值从原图一次降采样。
    private static func rasterized(source: NSImage, pointSize: CGFloat, scale: CGFloat) -> NSImage? {
        let pixels = Int((pointSize * scale).rounded())
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: pointSize, height: pointSize)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(
            in: NSRect(x: 0, y: 0, width: pointSize, height: pointSize),
            from: .zero, operation: .sourceOver, fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize))
        image.addRepresentation(rep)
        return image
    }
}
