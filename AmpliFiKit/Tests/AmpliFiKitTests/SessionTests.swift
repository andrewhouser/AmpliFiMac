import Foundation
import Testing
@testable import AmpliFiKit

struct SessionTests {
    private func signIn(_ router: FakeRouter, password: String = "secret",
                        timeout: Duration = .seconds(15)) async throws -> RouterSession {
        try await .signIn(transport: router, password: password, timeout: timeout)
    }

    @Test func signsInAndCallsOverAnEncryptedChannel() async throws {
        let router = FakeRouter(["Device.GetPerformanceInfo": .msgpack(Pack.map((Pack.int(1), Pack.int(5000)), (Pack.int(2), Pack.int(20))))])
        let session = try await signIn(router)
        #expect(try await RouterClient(session: session).throughput() == Throughput(downKbps: 5000, upKbps: 20))
        guard case .binary = router.rawFrames.last else { Issue.record("sent in the clear"); return }
    }

    @Test func neverSendsThePassword() async throws {
        let router = FakeRouter()
        _ = try? await signIn(router, password: "hunter2-unique")
        for case .text(let bytes) in router.rawFrames {
            let text = String(decoding: bytes, as: UTF8.self)
            #expect(!text.contains("hunter2-unique"))
            #expect(!text.contains(Data("hunter2-unique".utf8).base64EncodedString()))
        }
    }

    @Test func wrongPassword() async {
        await #expect(throws: RouterError.wrongPassword) { try await signIn(FakeRouter(), password: "nope") }
    }

    @Test func rejectsAnImpostor() async {
        let router = FakeRouter()
        router.lieAboutEvidence = true
        await #expect(throws: RouterError.self) { try await signIn(router) }
    }

    @Test func skipsEvents() async throws {
        let session = try await signIn(FakeRouter(["Device.InetCheck": .afterEvent(#"{"inet_status":3}"#)]))
        #expect(try await RouterClient(session: session).internet().health == .online)
    }

    @Test func refusalLeavesTheSessionUsable() async throws {
        let session = try await signIn(FakeRouter(["Device.InetCheck": .json(#"{"inet_status":1}"#)]))
        await #expect(throws: RouterError.refused(code: -3, message: "no such method")) { try await session.call(.boardInfo) }
        #expect(try await RouterClient(session: session).internet().health == .offline)
    }

    @Test func timesOutAndThenStaysClosed() async throws {
        let session = try await signIn(FakeRouter(["Device.InetCheck": .silence]), timeout: .seconds(3))
        await #expect(throws: RouterError.timedOut) { try await session.call(.internetCheck) }
        await #expect(throws: RouterError.timedOut) { try await session.call(.boardInfo) }
    }

    @Test func forgedFrameEndsTheSession() async throws {
        let session = try await signIn(FakeRouter(["Device.InetCheck": .garbage]))
        await #expect(throws: RouterError.self) { try await session.call(.internetCheck) }
    }

    /// Widening what the app can change should be a deliberate act.
    @Test func onlyKnownCallsCanChangeAnything() {
        #expect(Set(WriteCall.allCases.map(\.method)) == [
            "AddScheduledAccessControlDevices", "ModifyScheduledAccessControlDevices", "SetWanClientPause", "SpeedTestRun"])
        for call in ReadCall.allCases {
            #expect(call.method.hasPrefix("Get") || call == .internetCheck || call == .speedTestStatus)
        }
    }
}
