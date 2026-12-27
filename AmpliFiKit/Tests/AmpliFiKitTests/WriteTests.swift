import Foundation
import Testing
@testable import AmpliFiKit

struct WriteTests {
    private let known = MACAddress("02:aa:00:00:00:01")!
    private let new = MACAddress("02:aa:00:00:00:02")!

    /// A router with a working name table.
    private final class Table: @unchecked Sendable {
        var entries = try! WireValue(json: Data(#"{"02:AA:00:00:00:01":{"name":"Old","dscp":40}}"#.utf8)).map!
        var dropsOtherFields = false
        var ignoresWrites = false
        var writes: [String] = []

        func handle(_ name: String, _ value: WireValue) -> FakeRouter.Reply? {
            func json(_ v: WireValue) -> String { String(decoding: try! JSONEncoder().encode(v), as: UTF8.self) }
            if name == "Device.GetScheduledAccessControlDevices" { return .json(json(.map(entries))) }
            guard name.contains("ScheduledAccessControlDevices") else { return nil }
            writes.append(name)
            if !ignoresWrites {
                for (key, fields) in value.map! {
                    entries[key] = dropsOtherFields ? .map([.string("name"): fields["name"]!]) : fields
                }
            }
            return .json(#"{"changed":true}"#)
        }
    }

    private func client(_ table: Table) async throws -> RouterClient {
        let router = FakeRouter()
        router.handler = table.handle
        return RouterClient(session: try await .signIn(transport: router, password: "secret"))
    }

    @Test func renameKeepsOtherSettings() async throws {
        let table = Table()
        try await client(table).rename(known, to: "3D “Printer” é")
        #expect(table.writes == ["Device.ModifyScheduledAccessControlDevices"])
        #expect(table.entries.count == 1)
        #expect(table.entries.values.first?["name"] == .string("3D “Printer” é"))
        #expect(table.entries.values.first?["dscp"] == .int(40))
    }

    @Test func namingANewDeviceAddsIt() async throws {
        let table = Table()
        try await client(table).rename(new, to: "Lamp")
        #expect(table.writes == ["Device.AddScheduledAccessControlDevices"])
        #expect(table.entries[.string(new.description)]?["name"] == .string("Lamp"))
    }

    @Test func reportsARenameThatDidNotStick() async throws {
        for setUp in [{ (t: Table) in t.ignoresWrites = true }, { $0.dropsOtherFields = true }] {
            let table = Table()
            setUp(table)
            let client = try await client(table)
            await #expect(throws: RouterError.self) { try await client.rename(known, to: "New") }
        }
    }

    @Test func doesNotWriteWhenTheTableIsUnreadable() async throws {
        let router = FakeRouter(["Device.GetScheduledAccessControlDevices": .json("[1]")])
        let client = RouterClient(session: try await .signIn(transport: router, password: "secret"))
        await #expect(throws: RouterError.self) { try await client.rename(known, to: "New") }
        #expect(!router.requests.contains { $0.contains("Modify") || $0.contains("Add") })
    }

    @Test func pauseAndResume() async throws {
        nonisolated(unsafe) var sent: [WireValue] = []
        nonisolated(unsafe) var accept = true
        let router = FakeRouter()
        router.handler = { name, value in
            guard name == "ClusterNode.SetWanClientPause" else { return nil }
            sent.append(value)
            return .json(accept ? "true" : "false")
        }
        let client = RouterClient(session: try await .signIn(transport: router, password: "secret"))
        try await client.setPaused(known, true)
        try await client.setPaused(known, false)
        #expect(sent.map { $0["pause"] } == [.bool(true), .bool(false)])
        #expect(sent.allSatisfy { $0["mac"] == .string("02:aa:00:00:00:01") })
        accept = false
        await #expect(throws: RouterError.self) { try await client.setPaused(known, true) }
    }
}
