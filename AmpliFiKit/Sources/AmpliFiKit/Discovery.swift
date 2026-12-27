import Darwin
import Foundation

/// An AmpliFi unit's answer to a discovery probe, which needs no sign-in.
public struct DiscoveredUnit: Hashable, Sendable, Identifiable {
    public var id: MACAddress
    public var ip: IPv4Address
    public var name: String
    public var model: String?
    public var firmware: String?
    public var uptime: Duration?
    public var isRouter: Bool

    /// Ubiquiti's discovery reply: a 4-byte header, then type, 16-bit length, value.
    public init?(reply: [UInt8]) {
        guard reply.count >= 4, reply[0] == 1 else { return nil }
        var fields: [UInt8: [UInt8]] = [:]
        var i = 4
        while i + 3 <= reply.count {
            let length = Int(reply[i + 1]) << 8 | Int(reply[i + 2])
            guard i + 3 + length <= reply.count else { break }
            fields[reply[i]] = Array(reply[(i + 3)..<(i + 3 + length)])
            i += 3 + length
        }
        func text(_ type: UInt8) -> String? { fields[type].flatMap { WireValue.binary($0).text } }
        guard let mac = fields[0x01].flatMap(MACAddress.init(bytes:)),
              let ip = fields[0x04].flatMap(IPv4Address.init(bytes:))
                ?? fields[0x02].flatMap({ IPv4Address(bytes: Array($0.suffix(4))) }),
              let model = text(0x0c), model.hasPrefix("AFi-") else { return nil }
        id = mac
        self.ip = ip
        self.model = model
        name = text(0x0b) ?? model
        firmware = text(0x03)
        uptime = fields[0x0a].map { .seconds($0.reduce(Int64(0)) { $0 << 8 | Int64($1) }) }
        // Seen on AmpliFi Alien 4.0.8: the router answers 3 here, mesh points 2.
        isRouter = fields[0x0e] == [3]
    }
}

public enum Discovery {
    /// Broadcasts a probe and collects answers. An empty result can also mean
    /// that macOS has not granted Local Network access.
    public static func scan(seconds: Double = 2) async -> [DiscoveredUnit] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: blockingScan(seconds)) }
        }
    }

    private static func blockingScan(_ seconds: Double) -> [DiscoveredUnit] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { Darwin.close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        var wait = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))

        var target = sockaddr_in()
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = UInt16(10001).bigEndian
        target.sin_addr.s_addr = INADDR_BROADCAST.bigEndian
        let probe: [UInt8] = [1, 0, 0, 0]
        func sendProbe() {
            _ = withUnsafePointer(to: &target) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, probe, probe.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        var found: [MACAddress: DiscoveredUnit] = [:]
        var buffer = [UInt8](repeating: 0, count: 2048)
        let end = Date(timeIntervalSinceNow: seconds)
        var nextProbe = Date.distantPast
        while Date() < end {
            if Date() >= nextProbe {
                sendProbe()
                nextProbe = Date(timeIntervalSinceNow: 0.7)
            }
            let n = recv(fd, &buffer, buffer.count, 0)
            if n > 0, let unit = DiscoveredUnit(reply: Array(buffer[0..<n])) { found[unit.id] = unit }
        }
        return found.values.sorted { ($0.isRouter ? 0 : 1, $0.name) < ($1.isRouter ? 0 : 1, $1.name) }
    }
}
