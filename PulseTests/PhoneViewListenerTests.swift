import os
@testable import Pulse
import PulseCore
import RemoteLinkCore
import XCTest

/// 走本机回环的真实监听:不该放进来的请求拿不到数据(phone-view/01)。
final class PhoneViewListenerTests: XCTestCase {
    func testOnlyTheRightTokenReadsTheSnapshot() async throws {
        let snapshot = PhoneViewSnapshotBox(initialState: PhoneViewMailbox(snapshot: Data(#"{"ok":1}"#.utf8)))
        let listener = try await PhoneViewListener.start(
            address: XCTUnwrap(NetAddress("127.0.0.1")),
            port: 0,
            gate: Gate(token: "right", policy: LoopbackNetwork()),
            snapshot: snapshot
        )
        func fetch(token: String?) async throws -> (Int, String) {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(listener.port)/v1/snapshot"))
            var request = URLRequest(url: url, timeoutInterval: 5)
            if let token {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            return try (XCTUnwrap(response as? HTTPURLResponse).statusCode, String(bytes: data, encoding: .utf8) ?? "")
        }

        let accepted = try await fetch(token: "right")
        let wrong = try await fetch(token: "wrong")
        let missing = try await fetch(token: nil)
        await listener.stop()

        XCTAssertEqual(accepted.0, 200)
        XCTAssertEqual(accepted.1, #"{"ok":1}"#)
        XCTAssertEqual(wrong.0, 401)
        XCTAssertEqual(missing.0, 401)
    }
}
