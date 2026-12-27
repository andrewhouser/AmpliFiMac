import Foundation
import Testing
@testable import AmpliFiKit

/// Checks against a real router, without signing in or sending a password.
/// Run with: AMPLIFI_HOST=192.168.0.1 swift test --filter LiveTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AMPLIFI_HOST"] != nil))
struct LiveTests {
    let host = ProcessInfo.processInfo.environment["AMPLIFI_HOST"] ?? ""

    @Test func discoversTheRouter() async throws {
        let units = await Discovery.scan()
        let router = try #require(units.first { $0.ip.description == host })
        #expect(router.isRouter && router.model?.hasPrefix("AFi-") == true)
        print("LIVE units:", units.map { "\($0.name) \($0.ip) \($0.model ?? "") router=\($0.isRouter)" })
    }

    @Test func offersALoginChallenge() async throws {
        let transport = try #require(WebSocketTransport(host: host))
        try await transport.open()
        defer { transport.close() }
        let request = #"{"type":"call","iface":"com.ubnt.UnifiHome.Auth","seqId":0,"method":"SrpServerAuth","payload":{"value":{"user":"admin","caps":1}}}"#
        transport.send(.text(Array(request.utf8)))
        guard case .text(let bytes) = try await transport.receive() else { Issue.record("not text"); return }
        let value = try #require(try WireValue(json: Data(bytes))["payload"]?["value"])
        let b = try #require(value["B"]?.text.flatMap { Data(base64Encoded: $0) })
        #expect((250...257).contains(b.count) && value["s"]?.text != nil)
        print("LIVE challenge: B is \(b.count) bytes, caps \(String(describing: value["caps"]))")
    }
}
