import Foundation

/// Turns the running byte counts of Wi-Fi devices into speeds.
///
/// Alien 4.0.8 refreshes the counts about every 5 seconds, so comparing
/// readings closer together than that swings between zero and double. Speeds
/// are averaged over a few refreshes instead.
public struct TrafficTracker: Sendable {
    private struct Reading { var date: Date; var toDevice: Int64; var fromDevice: Int64; var unit: String? }
    private var history: [MACAddress: [Reading]] = [:]
    public static let window: TimeInterval = 16
    static let shortest: TimeInterval = 9

    public init() {}

    /// The average speed of each device over the window ending now. A device is
    /// left out until it has enough readings since it appeared, changed unit,
    /// or its counts restarted.
    public mutating func update(_ devices: [ClientDevice], at date: Date) -> [MACAddress: Throughput] {
        var speeds: [MACAddress: Throughput] = [:]
        var kept: [MACAddress: [Reading]] = [:]
        for d in devices {
            guard let to = d.bytesToDevice, let from = d.bytesFromDevice else { continue }
            var readings = (history[d.id] ?? []).filter { date.timeIntervalSince($0.date) <= Self.window }
            if let last = readings.last, last.unit != d.unitName || to < last.toDevice || from < last.fromDevice { readings = [] }
            readings.append(Reading(date: date, toDevice: to, fromDevice: from, unit: d.unitName))
            kept[d.id] = readings
            let first = readings[0], elapsed = date.timeIntervalSince(first.date)
            guard elapsed >= Self.shortest else { continue }
            func kbps(_ bytes: Int64) -> Int { Int(Double(bytes) * 8 / 1000 / elapsed) }
            speeds[d.id] = Throughput(downKbps: kbps(to - first.toDevice), upKbps: kbps(from - first.fromDevice))
        }
        history = kept
        return speeds
    }
}

/// The router's own internet speed test.
public struct SpeedTest: Hashable, Codable, Sendable {
    public enum Phase: Int, Codable, Sendable { case idle, preparing, ping, download, upload }
    public var phase: Phase
    /// Nil until a test has finished.
    public var succeeded: Bool?
    public var progress: Int
    public var latency: Int?
    public var downKbps: Int
    public var upKbps: Int
    public var date: Date?
    public var server: String?

    public init(phase: Phase, succeeded: Bool? = nil, progress: Int = 0, latency: Int? = nil, downKbps: Int = 0,
                upKbps: Int = 0, date: Date? = nil, server: String? = nil) {
        self.phase = phase
        self.succeeded = succeeded
        self.progress = progress
        self.latency = latency
        self.downKbps = downKbps
        self.upKbps = upKbps
        self.date = date
        self.server = server
    }
}

extension Parse {
    /// SpeedTestGetStatus: a map, or text holding JSON. Null means no test yet.
    static func speedTest(_ value: WireValue) throws -> SpeedTest {
        if value == .null { return SpeedTest(phase: .idle) }
        let v = try value.text.map { try WireValue(json: Data($0.utf8)) } ?? value
        guard v.map != nil, let phase = SpeedTest.Phase(rawValue: Int(v["test_state"]?.int ?? 0)) else {
            throw RouterError.protocolViolation("speed test")
        }
        func number(_ key: String) -> Int { Int(clamping: v[key]?.int ?? 0) }
        let time = number("timestamp")
        let place = [v["sponsor"]?.text ?? v["name"]?.text, v["city"]?.text].compactMap(\.self).filter { !$0.isEmpty }
        return SpeedTest(
            phase: phase, succeeded: number("test_result") == 0 ? nil : number("test_result") == 1,
            progress: number("progress"), latency: number("latency") > 0 ? number("latency") : nil,
            downKbps: number("speed_dl"), upKbps: number("speed_ul"),
            date: time > 0 ? Date(timeIntervalSince1970: TimeInterval(time)) : nil,
            server: place.isEmpty ? nil : place.joined(separator: ", "))
    }
}
