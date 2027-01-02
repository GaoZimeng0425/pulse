@testable import PulseCore
import XCTest

final class PhoneViewTests: XCTestCase {
    private func group(_ name: String, cpu: Double, memory: UInt64, orphan: Bool = false) -> ProcessGroup {
        ProcessGroup(
            id: orphan ? .orphan : .app(bundlePath: "/Applications/\(name).app"),
            name: name,
            processes: [],
            cpuPercent: cpu,
            memoryBytes: memory
        )
    }

    func testSnapshotRanksCpuAndMemoryIndependently() {
        let snapshot = PhoneViewSnapshot.make(
            takenAt: Date(timeIntervalSince1970: 1.5),
            cpuLoad: 42,
            memory: nil,
            groups: [group("a", cpu: 1, memory: 300), group("b", cpu: 9, memory: 100)]
        )

        XCTAssertEqual(snapshot.protocolVersion, 1)
        XCTAssertEqual(snapshot.takenAt, 1500)
        XCTAssertEqual(snapshot.cpuGroups.map(\.name), ["b", "a"])
        XCTAssertEqual(snapshot.memoryGroups.map(\.name), ["a", "b"])
    }

    func testSnapshotMarksOrphansAndCapsRows() {
        let many = (0 ..< 20).map { group("g\($0)", cpu: Double($0), memory: 1) }
        let snapshot = PhoneViewSnapshot.make(
            takenAt: Date(), cpuLoad: 0, memory: nil,
            groups: many + [group("lost", cpu: 99, memory: 1, orphan: true)]
        )

        XCTAssertEqual(snapshot.cpuGroups.count, PhoneViewSnapshot.rowLimit)
        XCTAssertEqual(snapshot.cpuGroups.first?.isOrphan, true)
        XCTAssertEqual(snapshot.cpuGroups.last?.isOrphan, false)
    }

    func testMemoryReadFailureIsAbsentNotZero() throws {
        let snapshot = PhoneViewSnapshot.make(takenAt: Date(), cpuLoad: 0, memory: nil, groups: [])

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot.encoded()) as? [String: Any])

        XCTAssertNil(object["memoryUsedBytes"])
        XCTAssertNil(object["memoryTotalBytes"])
    }

    func testParsesBearerToken() {
        let head = Data("GET /v1/snapshot HTTP/1.1\r\nauthorization: Bearer abc\r\n\r\n".utf8)

        XCTAssertEqual(
            PhoneViewHTTP.parse(head),
            .request(PhoneViewHTTP.Request(method: "GET", path: "/v1/snapshot", token: "abc"))
        )
    }

    func testParseWaitsForFullHeadAndRejectsOversized() {
        XCTAssertEqual(PhoneViewHTTP.parse(Data("GET / HTTP/1.1\r\n".utf8)), .incomplete)
        XCTAssertEqual(PhoneViewHTTP.parse(Data(repeating: 0x61, count: 9000)), .invalid)
        XCTAssertEqual(PhoneViewHTTP.parse(Data("nonsense\r\n\r\n".utf8)), .invalid)
    }

    func testOnlyGetSnapshotIsServed() {
        let body = Data("{}".utf8)
        func status(_ method: String, _ path: String, snapshot: Data?) -> Int {
            PhoneViewHTTP.respond(to: .init(method: method, path: path, token: nil), snapshot: snapshot).status
        }

        XCTAssertEqual(status("GET", "/v1/snapshot", snapshot: body), 200)
        XCTAssertEqual(status("GET", "/v1/snapshot", snapshot: nil), 503)
        XCTAssertEqual(status("POST", "/v1/snapshot", snapshot: body), 404)
        XCTAssertEqual(status("GET", "/", snapshot: body), 404)
    }
}
