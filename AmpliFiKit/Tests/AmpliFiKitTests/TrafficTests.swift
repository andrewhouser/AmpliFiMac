import Foundation
import Testing
@testable import AmpliFiKit

struct TrafficTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private func device(_ last: UInt8 = 1, down: Int64?, up: Int64?, unit: String = "Home") -> ClientDevice {
        ClientDevice(id: MACAddress(bytes: [2, 0, 0, 0, 0, last])!, name: "", connection: .wifi(.ghz5), unitName: unit,
                     bytesFromDevice: up, bytesToDevice: down)
    }

    @Test func averagesOverTheRoutersRefreshes() {
        var tracker = TrafficTracker()
        // 125 kB/s, refreshed every 5 s but read every 3 s.
        for second in stride(from: 0, through: 60, by: 3) {
            let refreshed = Int64(second / 5 * 5)
            let speeds = tracker.update([device(down: refreshed * 125_000, up: 0), device(2, down: nil, up: nil)], at: start + Double(second))
            if second < 9 { #expect(speeds.isEmpty) }
            if second >= 15 {
                #expect(speeds.count == 1)
                #expect((600...1400).contains(speeds.values.first?.downKbps ?? 0))
            }
        }
    }

    @Test func startsOverWhenReadingsCannotBeCompared() {
        for (next, delay) in [(device(down: 10, up: 900), 3.0), (device(down: 5000, up: 900, unit: "Office"), 3), (device(down: 5000, up: 900), 60)] {
            var tracker = TrafficTracker()
            for t in [0.0, 5, 10] { _ = tracker.update([device(down: 1000, up: 800)], at: start + t) }
            #expect(tracker.update([next], at: start + 10 + delay).isEmpty)
            #expect(tracker.update([next], at: start + 20 + delay).values.first == Throughput(downKbps: 0, upKbps: 0))
        }
    }

    @Test func speedTestStatus() async throws {
        let json = #"{"test_state":3,"test_result":0,"progress":40,"latency":12,"speed_dl":95000,"name":"Chicago","timestamp":1700000000}"#
        let running = try Parse.speedTest(.string(json))
        #expect(running == SpeedTest(phase: .download, progress: 40, latency: 12, downKbps: 95000, date: start, server: "Chicago"))
        #expect(try Parse.speedTest(WireValue(json: Data(json.utf8))) == running)
        #expect(try Parse.speedTest(.null).phase == .idle)
        #expect(throws: RouterError.self) { try Parse.speedTest(.int(1)) }

        let router = FakeRouter(["Device.SpeedTestRun": .json("true"), "Device.SpeedTestGetStatus": .json(#"{"test_state":0,"test_result":2}"#)])
        let client = RouterClient(session: try await .signIn(transport: router, password: "secret"))
        try await client.startSpeedTest()
        #expect(try await client.speedTest().succeeded == false)
    }
}
