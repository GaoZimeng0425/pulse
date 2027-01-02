@testable import PulseCore
import XCTest

final class PhoneViewCardTests: XCTestCase {
    func testTrendKeepsTheSameFortyFourSlotsAsTheMacStrip() {
        let card = PhoneViewCard.make(
            key: "cpu", title: "CPU", caption: "当前", value: "61", unit: "%",
            chip: nil, stats: [], trend: (0 ..< 60).map(Double.init), max: 100
        )

        XCTAssertEqual(card.trend.count, 44)
        XCTAssertEqual(card.trend.last, 59)
    }
}
