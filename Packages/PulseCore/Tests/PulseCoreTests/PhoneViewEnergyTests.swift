@testable import PulseCore
import XCTest

final class PhoneViewEnergyTests: XCTestCase {
    func testSharesAreOfTheWholeMachine() {
        let energy = PhoneViewEnergy.make(
            apps: [("Xcode", 30), ("Dia", 10)], agents: [("Claude", 20, 3)], totalImpact: 100
        )

        XCTAssertEqual(energy?.apps.map(\.share), [0.3, 0.1])
        XCTAssertEqual(energy?.agents, [.init(name: "Claude", share: 0.2, index: 20, processes: 3)])
    }

    func testNoTotalMeansNoReadingInsteadOfZero() {
        XCTAssertNil(PhoneViewEnergy.make(apps: [("Xcode", 1)], agents: [], totalImpact: 0))
    }

    func testIconsRouteServesWhatTheMacPrepared() {
        let request = PhoneViewHTTP.Request(method: "GET", path: "/v1/icons", token: "t")

        XCTAssertEqual(PhoneViewHTTP.respond(to: request, snapshot: nil, icons: Data("{}".utf8)).status, 200)
        XCTAssertEqual(PhoneViewHTTP.respond(to: request, snapshot: Data(), icons: nil).status, 503)
    }

    func testGroupCarriesItsCategory() {
        let snapshot = PhoneViewSnapshot.make(
            takenAt: Date(), cpuLoad: 0, memory: nil,
            groups: [ProcessGroup(id: .orphan, name: "孤儿进程", processes: [], cpuPercent: 1, memoryBytes: 1)],
            agents: .empty, todayTokens: nil, instanceID: "mac-1"
        )

        XCTAssertEqual(snapshot.cpuGroups.first?.category, "orphan")
    }
}
