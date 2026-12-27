import Foundation

public struct MeshUnit: Identifiable, Hashable, Sendable {
    public enum Role: Sendable { case router, meshPoint, unknown }

    public var id: MACAddress
    public var name: String
    public var role: Role
    public var isOnline: Bool
    public var ip: IPv4Address?
    public var model: String?
    public var firmware: String?
    public var uptime: Duration?
    /// The wireless link back to the router; nil for the router itself.
    public var backhaulBand: Band?
    public var backhaulSignal: Int?

    public init(id: MACAddress, name: String, role: Role, isOnline: Bool, ip: IPv4Address? = nil, model: String? = nil,
                firmware: String? = nil, uptime: Duration? = nil, backhaulBand: Band? = nil, backhaulSignal: Int? = nil) {
        self.id = id
        self.name = name
        self.role = role
        self.isOnline = isOnline
        self.ip = ip
        self.model = model
        self.firmware = firmware
        self.uptime = uptime
        self.backhaulBand = backhaulBand
        self.backhaulSignal = backhaulSignal
    }
}

public enum Band: Hashable, Sendable, CustomStringConvertible {
    case ghz2, ghz5, other(Int)

    init(code: Int64) {
        self = switch code {
        case 1: .ghz2
        case 2: .ghz5
        default: .other(Int(code))
        }
    }

    public var description: String {
        switch self {
        case .ghz2: "2.4 GHz"
        case .ghz5: "5 GHz"
        case .other(let code): "band \(code)"
        }
    }
}

public enum Connection: Hashable, Sendable, CustomStringConvertible {
    case wired
    /// The band is nil when the router only says "wireless".
    case wifi(Band?)
    case unknown

    public var description: String {
        switch self {
        case .wired: "Ethernet"
        case .wifi(let band?): "Wi-Fi \(band)"
        case .wifi(nil): "Wi-Fi"
        case .unknown: "Unknown"
        }
    }

    public var isWiFi: Bool { if case .wifi = self { true } else { false } }
}

public struct ClientDevice: Identifiable, Hashable, Sendable {
    public var id: MACAddress
    public var name: String
    public var hostName: String?
    public var ip: IPv4Address?
    public var connection: Connection
    /// "Guest", "IoT" and so on; nil for the main network and wired devices.
    public var network: String?
    public var unitName: String?
    /// A 0-100 score on Alien 4.0.8; not dBm.
    public var signal: Int?
    /// Bytes the device has sent and received, as counted by its unit.
    public var bytesFromDevice: Int64?
    public var bytesToDevice: Int64?
    public var isPaused = false

    public init(id: MACAddress, name: String, hostName: String? = nil, ip: IPv4Address? = nil, connection: Connection,
                network: String? = nil, unitName: String? = nil, signal: Int? = nil,
                bytesFromDevice: Int64? = nil, bytesToDevice: Int64? = nil) {
        self.id = id
        self.name = name
        self.hostName = hostName
        self.ip = ip
        self.connection = connection
        self.network = network
        self.unitName = unitName
        self.signal = signal
        self.bytesFromDevice = bytesFromDevice
        self.bytesToDevice = bytesToDevice
    }

    public var mac: MACAddress { id }
    /// The router's 32-bit byte counters stop here instead of wrapping.
    public static let byteCounterLimit = Int64(UInt32.max)

    /// Whether every word of the query appears somewhere useful.
    public func matches(_ query: String) -> Bool {
        let fields = [name, hostName, ip?.description, mac.description, connection.description, network, unitName]
            .compactMap(\.self)
        let bareMAC = mac.description.replacing(":", with: "")
        return query.split(separator: " ").allSatisfy { word in
            let bare = word.filter { !":-".contains($0) }
            return fields.contains { $0.localizedCaseInsensitiveContains(word) }
                || (!bare.isEmpty && bareMAC.localizedCaseInsensitiveContains(bare))
        }
    }
}

public struct InternetStatus: Hashable, Sendable {
    public enum Health: Sendable { case offline, limited, online, unknown }
    public var health: Health
    /// The router's own words.
    public var detail: String?
    public var provider: String?

    public init(health: Health, detail: String? = nil, provider: String? = nil) {
        self.health = health
        self.detail = detail
        self.provider = provider
    }
}

public struct Throughput: Hashable, Sendable {
    public var downKbps: Int
    public var upKbps: Int

    public init(downKbps: Int, upKbps: Int) {
        self.downKbps = downKbps
        self.upKbps = upKbps
    }
}
