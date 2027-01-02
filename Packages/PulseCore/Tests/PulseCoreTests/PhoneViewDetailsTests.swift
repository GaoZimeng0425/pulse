@testable import PulseCore
import XCTest

final class PhoneViewDetailsTests: XCTestCase {
    func testCalendarOnlyCarriesDaysWithUsage() {
        let days = PhoneViewDetails.calendar([
            AgentDayTotal(day: "2026-12-31", total: 0),
            AgentDayTotal(day: "2027-01-01", total: 7),
        ])

        XCTAssertEqual(days, [.init(day: "2027-01-01", total: 7)])
    }

    func testCurveKeepsGapsAndGrid() {
        let curve = PhoneViewDetails.curve(HistorySeries(
            metric: .memory, breakdown: nil, range: .hour1,
            startSeconds: 100, bucketSeconds: 60, values: [1.23456, nil]
        ))

        XCTAssertEqual(curve.metric, "memory")
        XCTAssertEqual(curve.range, "hour1")
        XCTAssertEqual(curve.values, [1.23, nil])
        XCTAssertEqual(curve.start, 100)
    }

    func testDetailsRoute() {
        let request = PhoneViewHTTP.Request(method: "GET", path: "/v1/details", token: "t")

        XCTAssertEqual(PhoneViewHTTP.respond(to: request, snapshot: nil, details: Data("{}".utf8)).status, 200)
        XCTAssertEqual(PhoneViewHTTP.respond(to: request, snapshot: Data()).status, 503)
    }
}
