@testable import PulseCore
import XCTest

final class PhoneViewSeriesTests: XCTestCase {
    private func add(
        _ series: PhoneViewSeries,
        at seconds: Double,
        cpu: Double,
        temp: Double? = nil
    ) -> PhoneViewSeries {
        series.appending(
            at: Date(timeIntervalSince1970: seconds), cpuLoad: cpu, memoryBytes: 10, downBytesPerSecond: 2,
            temperature: temp
        )
    }

    func testKeepsOnePointPerFiveSecondsEvenWhenRoundsAreFaster() {
        var series = PhoneViewSeries()
        for second in 0 ... 10 {
            series = add(series, at: Double(second), cpu: Double(second))
        }

        XCTAssertEqual(series.points.map(\.cpuLoad), [0, 5, 10])
    }

    func testDropsPointsOlderThanTenMinutes() {
        var series = add(PhoneViewSeries(), at: 0, cpu: 1)
        series = add(series, at: 300, cpu: 2)
        series = add(series, at: 601, cpu: 3)

        XCTAssertEqual(series.points.map(\.cpuLoad), [2, 3])
    }

    func testSnapshotCarriesVitalsAndSeries() throws {
        let series = add(add(PhoneViewSeries(), at: 0, cpu: 1, temp: 50), at: 5, cpu: 2)
        let vitals = PhoneViewVitals(gpuPercent: 12, cpuTemperature: 56, fanRPM: 2160)

        let snapshot = PhoneViewSnapshot.make(
            takenAt: Date(), cpuLoad: 0, memory: nil, groups: [], agents: .empty,
            todayTokens: nil, instanceID: "mac-1", vitals: vitals, series: series, dailyTokens: [0, 7]
        )

        XCTAssertEqual(snapshot.vitals.gpuPercent, 12)
        XCTAssertEqual(snapshot.series.cpu, [1, 2])
        XCTAssertEqual(snapshot.series.memory, [10, 10])
        XCTAssertEqual(snapshot.series.temperature, [50])
        XCTAssertEqual(snapshot.dailyTokens, [0, 7])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot.encoded()) as? [String: Any])
        XCTAssertNil((object["vitals"] as? [String: Any])?["batteryPercent"])
    }

    func testDailyTokensAreOldestFirstAndZeroFilled() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let now = Date(timeIntervalSince1970: 3 * 86400 + 100)

        let values = PhoneViewSeries.dailyTokens(
            totals: [("1970-01-04", 5), ("1970-01-02", 3), ("1970-01-02", 1), ("1969-01-01", 99)],
            days: 4, calendar: calendar, now: now
        )

        XCTAssertEqual(values, [0, 4, 0, 5])
    }
}
