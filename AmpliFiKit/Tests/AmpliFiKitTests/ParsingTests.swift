import Foundation
import Testing
@testable import AmpliFiKit

/// All names and addresses are invented; the shapes follow the protocol.
struct ParsingTests {
    static let router = MACAddress("02:00:00:00:00:01")!
    static let hall = MACAddress("02:00:00:00:00:02")!
    /// These six bytes are printable ASCII, as some real addresses are.
    static let textual = MACAddress(bytes: Array("$ZLW1-".utf8))!
    static let units = [
        MeshUnit(id: router, name: "Home", role: .router, isOnline: true),
        MeshUnit(id: hall, name: "Hall", role: .meshPoint, isOnline: true),
    ]

    @Test func msgpackScalars() throws {
        #expect(try WireValue(msgpack: [0xd0, 0xc9]) == .int(-55))
        #expect(try WireValue(msgpack: [0xd1, 0xff, 0x00]) == .int(-256))
        #expect(try WireValue(msgpack: [0xff]) == .int(-1))
        #expect(try WireValue(msgpack: [0xcd, 0x01, 0x00]) == .int(256))
        #expect(try WireValue(msgpack: [0xcb, 0x3f, 0xf8, 0, 0, 0, 0, 0, 0]) == .double(1.5))
        #expect(try WireValue(msgpack: [0xa2, 0xff, 0xfe]) == .binary([0xff, 0xfe]))
        #expect(try WireValue(msgpack: [0xd9, 0x02, 0x68, 0x69]) == .string("hi"))
        #expect(try WireValue(msgpack: [0x92, 0xc0, 0xc3]) == .array([.null, .bool(true)]))
    }

    @Test(arguments: [[], [0xd9], [0xa5, 0x61], [0xdd, 0xff, 0xff, 0xff, 0xff], [0xc6, 0xff, 0xff, 0xff, 0xff], [0xc1]] as [[UInt8]])
    func malformedMsgpackThrows(_ bytes: [UInt8]) {
        #expect(throws: RouterError.self) { try WireValue(msgpack: bytes) }
    }

    @Test func deeplyNestedMsgpackThrows() {
        #expect(throws: RouterError.self) { try WireValue(msgpack: [UInt8](repeating: 0x91, count: 5000)) }
    }

    @Test func addresses() {
        #expect(MACAddress("28:F5:2B:00:00:0A")?.description == "28:f5:2b:00:00:0a")
        #expect(MACAddress("nonsense") == nil)
        #expect(IPv4Address("192.0.2.10")! > IPv4Address("192.0.2.9")!)
        #expect(IPv4Address("0.0.0.0") == nil)
        #expect(IPv4Address("192.0.2") == nil && IPv4Address("192.0.2.256") == nil)
        #expect(WireValue.string("$ZLW1-").mac == Self.textual)
    }

    @Test func meshUnits() throws {
        let peers = Parse.peers(try WireValue(msgpack: Pack.map(
            (Pack.bin(Self.hall.bytes), Pack.array(Pack.str("Hall"), Pack.int(2), Pack.bin([192, 0, 2, 15]), Pack.int(3600),
                                                   Pack.int(0), Pack.int(2), Pack.int(-61), Pack.bin(Self.router.bytes))),
            (Pack.str("$ZLW1-"), Pack.array(Pack.str("Den"), Pack.int(2))),
            (Pack.bin([1, 2]), Pack.array(Pack.str("bad key"), Pack.int(2))))))
        #expect(peers.count == 2)
        let hall = try #require(peers.first { $0.id == Self.hall })
        #expect(hall.ip == IPv4Address("192.0.2.15") && hall.uptime == .seconds(3600))
        #expect(hall.backhaulBand == .ghz5 && hall.backhaulSignal == -61)
        #expect(peers.contains { $0.id == Self.textual && $0.name == "Den" && $0.backhaulSignal == nil })
    }

    @Test func clientsFromBothLists() throws {
        let list = try WireValue(json: Data("""
            {"02:aa:00:00:00:01": {"connection": "wireless", "peer": "02:00:00:00:00:02", "host_name": "cam1", "description": "Camera", "ip": "192.0.2.22", "wan_paused": true},
             "02:aa:00:00:00:02": {"connection": "ethernet", "host_name": "laptop", "ip": "192.0.2.23", "port": 0},
             "02:aa:00:00:00:03": {"connection": "ethernet", "port": 1}}
            """.utf8))
        func client(_ last: UInt8, _ options: [UInt8]) -> [UInt8] { Pack.map((Pack.bin([2, 0xaa, 0, 0, 0, last]), options)) }
        let info = Pack.map((Pack.int(3), Pack.int(-55)), (Pack.int(5), Pack.int(1000)), (Pack.int(6), Pack.int(9000)),
                            (Pack.int(15), Pack.bin([192, 0, 2, 99])), (Pack.int(17), Pack.str("tv")))
        let wifi = Parse.associations(try WireValue(msgpack: Pack.map(
            (Pack.bin(Self.hall.bytes), Pack.map((Pack.int(2), Pack.map((Pack.int(3), client(1, info)))))),
            (Pack.bin(Self.router.bytes), Pack.map((Pack.int(1), Pack.map(
                (Pack.int(4), client(9, info)),      // a guest missing from the main list
                (Pack.int(6), client(8, info)),      // mesh backhaul, not a device
                (Pack.int(3), client(2, info)))))))) // stale: now on a cable
        )
        let devices = try Parse.clients(list, associations: wifi, units: Self.units)
        #expect(devices.map(\.name) == ["02:aa:00:00:00:03", "Camera", "laptop", "tv"])

        #expect(devices.map(\.isPaused) == [false, true, false, false])

        let camera = devices[1]
        #expect(camera.connection == .wifi(.ghz5) && camera.unitName == "Hall" && camera.signal == -55)
        #expect(camera.ip == IPv4Address("192.0.2.22") && camera.network == nil)
        #expect(camera.bytesToDevice == 1000 && camera.bytesFromDevice == 9000)
        #expect(devices[2].connection == .wired && devices[2].signal == nil && devices[2].unitName == "Home")
        #expect(devices[2].bytesToDevice == nil && devices[2].bytesFromDevice == nil)
        #expect(devices[3].network == "Guest" && devices[3].ip == IPv4Address("192.0.2.99") && devices[3].unitName == "Home")
    }

    @Test func associationsWithoutUnitLevel() throws {
        let value = try WireValue(msgpack: Pack.map((Pack.int(1), Pack.map((Pack.int(3), Pack.map(
            (Pack.bin(Self.hall.bytes), Pack.map((Pack.int(3), Pack.int(40))))))))))
        let a = try #require(Parse.associations(value).first)
        #expect(a.unit == nil && a.band == .ghz2 && a.signal == 40)
    }

    @Test func fullCountersReplaceCappedOnes() throws {
        func big(_ v: UInt64) -> [UInt8] { [0xcf] + withUnsafeBytes(of: v.bigEndian, Array.init) }
        let options = Pack.map((Pack.int(5), Pack.int(Int(UInt32.max))), (Pack.int(6), Pack.int(7)), (Pack.int(29), big(146_603_078_843)))
        let value = try WireValue(msgpack: Pack.map((Pack.int(2), Pack.map((Pack.int(3), Pack.map((Pack.bin(Self.hall.bytes), options)))))))
        let a = try #require(Parse.associations(value).first)
        #expect(a.toDevice == 146_603_078_843 && a.fromDevice == 7)
    }

    @Test func clientListEdgeCases() throws {
        #expect(try Parse.clients(.null, associations: [], units: []).isEmpty)
        #expect(throws: RouterError.self) { try Parse.clients(.array([]), associations: [], units: []) }
        #expect(WireValue.string(#"{"a":1}"#).unwrappingJSON["a"] == .int(1))
        #expect(WireValue.string("{not json").unwrappingJSON == .string("{not json"))
    }

    @Test func search() {
        let d = ClientDevice(id: MACAddress("28:f5:2b:00:00:0a")!, name: "3D Printer", hostName: "kobra",
                             ip: IPv4Address("192.0.2.241"), connection: .wifi(.ghz2), unitName: "Office")
        for hit in ["", "printer", "KOBRA", "2.241", "28:f5", "28F52B", "28-f5-2b", "printer office", "2.4 ghz"] {
            #expect(d.matches(hit), "\(hit)")
        }
        for miss in ["laptop", "printer hall", "28:f6"] { #expect(!d.matches(miss), "\(miss)") }
    }

    @Test func discoveryReply() throws {
        func field(_ type: UInt8, _ value: [UInt8]) -> [UInt8] { [type, 0, UInt8(value.count)] + value }
        let reply = [1, 0, 0, 0] + field(0x0c, Array("AFi-ALN-R".utf8)) + field(0x0b, Array("Home".utf8))
            + field(0x03, Array("AFi-ALN-R.4.0.8.0-g0000000".utf8)) + field(0x01, Self.router.bytes)
            + field(0x0e, [3]) + field(0x0a, [0, 1, 0x51, 0x80]) + field(0x04, [192, 0, 2, 1])
        let unit = try #require(DiscoveredUnit(reply: reply))
        #expect(unit.name == "Home" && unit.isRouter && unit.uptime == .seconds(86400) && unit.id == Self.router)
        #expect(unit.ip == IPv4Address("192.0.2.1") && unit.firmware == "AFi-ALN-R.4.0.8.0-g0000000")
        #expect(DiscoveredUnit(reply: Array(reply.prefix(20))) == nil)
        #expect(DiscoveredUnit(reply: []) == nil)
    }

    @Test func unitsCombineEverySource() async throws {
        let router = FakeRouter([
            "ClusterNode.GetRegisteredNodeList": .msgpack(Pack.map(
                (Pack.bin(Self.router.bytes), Pack.array(Pack.str("Home"), Pack.int(1), Pack.str("AFi-ALN-R"))),
                (Pack.bin(Self.hall.bytes), Pack.array(Pack.str("Hall"), Pack.int(2), Pack.str("AFi-ALN-R"))),
                (Pack.str("$ZLW1-"), Pack.array(Pack.str("Attic"), Pack.int(2))))),
            "ClusterNode.GetPeerList": .msgpack(Pack.map(
                (Pack.bin(Self.hall.bytes), Pack.array(Pack.str("Hall"), Pack.int(2), Pack.bin([192, 0, 2, 15]))))),
            "Device.FriendlyName": .json(#""Home""#), "Unsecure.Uptime": .json("120"),
            "Device.GetFirmwareInfo": .msgpack(Pack.map((Pack.int(2), Pack.str("4.0.8")))),
        ])
        let client = RouterClient(session: try await .signIn(transport: router, password: "secret"))
        let units = try await client.units(host: "192.0.2.1")
        #expect(units.map(\.name) == ["Home", "Attic", "Hall"])
        #expect(units.map(\.isOnline) == [true, false, true])
        #expect(units[0].uptime == .seconds(120) && units[0].firmware == "4.0.8" && units[0].ip == IPv4Address("192.0.2.1"))
        #expect(units[2].model == "AFi-ALN-R")
    }

    @Test func diagnosticsHideIdentifyingText() throws {
        let value = try WireValue(json: Data("""
            {"02:aa:00:00:00:01": {"host_name": "secret-laptop", "ip": "192.0.2.22", "signal": -50},
             "02:aa:00:00:00:02": {"signal": -70, "list": [1, {"x": false}]}, "MyNetwork": true}
            """.utf8))
        let text = Diagnostics.outline(value)
        for leak in ["secret", "192.0.2", "02:aa", "MyNetwork"] { #expect(!text.contains(leak)) }
        #expect(text.contains("host_name (1): text") && text.contains("signal (2): int -70 to -50") && text.contains("x: false"))
    }
}
