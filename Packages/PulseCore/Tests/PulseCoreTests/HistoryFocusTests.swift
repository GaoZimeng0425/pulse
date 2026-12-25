@testable import PulseCore
import XCTest

/// 接缝:告警通知 → 历史尖峰定位(alert-spike-route/02)的两条纯映射。
/// 全合成时刻,零真实等待。覆盖:时刻 → 能装下它的最小范围(四档 / 恰在边界 /
/// 早于 30 天 / 晚于 now);置顶桶序号与向早吸附规则(该桶有数 / 该桶空且左侧
/// 有数 / 该桶空且只有右侧有数 / 全空 / 时刻早于窗起点 / 越过窗尾钳位)。
final class HistoryFocusTests: XCTestCase {
    // MARK: - 时刻 → 最小范围(HistoryRange.minimal)

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func range(elapsedSeconds: TimeInterval) -> HistoryRange {
        HistoryRange.minimal(containing: now.addingTimeInterval(-elapsedSeconds), now: now)
    }

    func testWithinTheHourMapsToHour1() {
        XCTAssertEqual(range(elapsedSeconds: 1800), .hour1)
    }

    func testExactlyOnHourBoundaryStaysHour1() {
        // 窗左闭:恰在 now − 1h 的时刻仍被近 1 小时装下(与 bounds 的 ts >= start 一致)。
        XCTAssertEqual(range(elapsedSeconds: 3600), .hour1)
    }

    func testPastHourBoundaryMapsToDay1() {
        XCTAssertEqual(range(elapsedSeconds: 3601), .day1)
        XCTAssertEqual(range(elapsedSeconds: 86400), .day1, "恰在 24 小时边界")
    }

    func testPastDayBoundaryMapsToDays7() {
        XCTAssertEqual(range(elapsedSeconds: 86401), .days7)
        XCTAssertEqual(range(elapsedSeconds: 7 * 86400), .days7, "恰在 7 天边界")
    }

    func testPastWeekAndBeyondMapsToDays30() {
        XCTAssertEqual(range(elapsedSeconds: 7 * 86400 + 1), .days30)
        XCTAssertEqual(range(elapsedSeconds: 30 * 86400), .days30, "恰在 30 天边界:落 30 天档")
        XCTAssertEqual(range(elapsedSeconds: 400 * 86400), .days30, "早于 30 天也落 30 天,不为它抬档")
    }

    func testMomentAfterNowMapsToHour1() {
        // 时钟偏差防御:时刻晚于 now 按最近一档(elapsed 钳 0)。
        XCTAssertEqual(
            HistoryRange.minimal(containing: now.addingTimeInterval(60), now: now), .hour1
        )
    }

    // MARK: - 时刻 → 置顶桶序号(HistoryCurveHover.pinnedBucketIndex)

    private func pinned(
        _ momentSeconds: Int,
        start: Int = 0,
        bucket: Int = 60,
        values: [Double?]
    ) -> Int? {
        HistoryCurveHover.pinnedBucketIndex(
            momentSeconds: momentSeconds, startSeconds: start, bucketSeconds: bucket, values: values
        )
    }

    func testMomentOnFilledBucketPinsIt() {
        XCTAssertEqual(pinned(90, values: [nil, 2, nil, 3]), 1, "时刻所在桶有数 = 钉它")
    }

    func testEmptyBucketSnapsBackwardToNearestFilled() {
        // 桶 2 空,左侧桶 1 也空,桶 0 有数 → 向早吸附到 0。
        XCTAssertEqual(pinned(150, values: [1, nil, nil, 3]), 0)
    }

    func testEmptyBucketWithOnlyRightSideDataYieldsNil() {
        // 左侧全空、右侧才有数:不钉到更晚的点上去(告警时刻的读数只会在它之前)。
        XCTAssertNil(pinned(90, values: [nil, nil, 3, 4]))
    }

    func testAllEmptyYieldsNil() {
        XCTAssertNil(pinned(90, values: [nil, nil, nil]))
        XCTAssertNil(pinned(90, values: []))
    }

    func testMomentBeforeWindowStartYieldsNil() {
        // 早于窗起点(范围映射已落 30 天仍装不下)不画,不钳到首桶伪造位置。
        XCTAssertNil(pinned(-10, values: [1, 2]))
    }

    func testMomentBeyondWindowEndClampsToLastBucket() {
        // 时刻越过窗尾(触发时刻贴近 now、当前分钟未满桶不画)钳到最后桶;
        // 末桶空再向早吸附。
        XCTAssertEqual(pinned(600, bucket: 60, values: [1, nil, 3]), 2)
        XCTAssertEqual(pinned(600, bucket: 60, values: [1, nil, nil]), 0)
    }

    func testMomentExactlyOnBucketBoundaryBelongsToLaterBucket() {
        // 桶网格左闭:120 秒落在桶 [120, 180) = 序号 2。
        XCTAssertEqual(pinned(120, values: [1, 2, 3]), 2)
    }
}
