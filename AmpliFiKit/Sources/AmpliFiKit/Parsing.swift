// Field meanings are from github.com/borud/amplifi, Apache License 2.0.
import Foundation

enum Parse {
    /// GetPeerList: MAC -> [name, role, ip, uptime, flags, band, rssi, master].
    static func peers(_ value: WireValue) -> [MeshUnit] {
        (value.map ?? [:]).compactMap { key, entry in
            guard let mac = key.mac, let f = entry.array, f.count >= 2 else { return nil }
            func at(_ i: Int) -> WireValue? { i < f.count ? f[i] : nil }
            return MeshUnit(
                id: mac, name: at(0)?.text ?? mac.description, role: role(at(1)), isOnline: true,
                ip: at(2)?.ip, uptime: at(3)?.int.map { .seconds($0) },
                backhaulBand: at(5)?.int.map(Band.init), backhaulSignal: at(6)?.int.map { Int($0) })
        }
    }

    /// GetRegisteredNodeList: MAC -> [name, role, platform].
    static func registeredUnits(_ value: WireValue) -> [MeshUnit] {
        (value.map ?? [:]).compactMap { key, entry in
            guard let mac = key.mac, let f = entry.array, f.count >= 2, let name = f[0].text else { return nil }
            return MeshUnit(id: mac, name: name, role: role(f[1]), isOnline: false,
                            model: f.count > 2 ? f[2].text : nil)
        }
    }

    private static func role(_ value: WireValue?) -> MeshUnit.Role {
        switch value?.int {
        case 1: .router
        case 2: .meshPoint
        default: .unknown
        }
    }

    struct Association {
        var mac: MACAddress
        var unit: MACAddress?
        var band: Band
        var network: Int64
        var signal: Int?
        var toDevice: Int64?
        var fromDevice: Int64?
        var ip: IPv4Address?
        var hostName: String?
        var description: String?
    }

    /// GetWifiClientInfo: unit -> band -> network -> client -> options.
    /// The Device variant has no unit level; its top keys are band codes.
    static func associations(_ value: WireValue) -> [Association] {
        guard let top = value.map else { return [] }
        let units: [(MACAddress?, WireValue)] = top.keys.contains { $0.int != nil }
            ? [(nil, value)] : top.map { ($0.key.mac, $0.value) }
        var out: [Association] = []
        for (unit, bands) in units {
            for (band, networks) in bands.map ?? [:] {
                for (network, clients) in networks.map ?? [:] {
                    for (client, o) in clients.map ?? [:] {
                        guard let mac = client.mac, o.map != nil,
                              let bandCode = band.int, let networkCode = network.int else { continue }
                        // 29 and 30 are 64-bit versions, sent once 5 and 6 are full.
                        // "rx" (5) and "tx" (6) are from the device's side. Measured on
                        // Alien 4.0.8: fetching 4.9 MB from a printer raised 6, not 5.
                        out.append(Association(
                            mac: mac, unit: unit, band: Band(code: bandCode), network: networkCode,
                            signal: o[3]?.int.map { Int($0) }, toDevice: (o[29] ?? o[5])?.int, fromDevice: (o[30] ?? o[6])?.int,
                            ip: o[15]?.ip, hostName: o[17]?.text, description: o[18]?.text))
                    }
                }
            }
        }
        return out
    }

    /// Networks that carry the units' own traffic rather than devices.
    private static let internalNetworks: Set<Int64> = [1, 2, 6]

    private static func networkName(_ code: Int64) -> String? {
        switch code {
        case 3: nil
        case 4: "Guest"
        case 5: "Device"
        case 7: "Friend"
        case 8: "IoT"
        default: "Network \(code)"
        }
    }

    /// Combines GetClientInfo (MAC -> fields) with the Wi-Fi associations.
    static func clients(_ value: WireValue, associations: [Association], units: [MeshUnit]) throws -> [ClientDevice] {
        guard value == .null || value.map != nil else { throw RouterError.protocolViolation("client list") }
        let unitMACs = Set(units.map(\.id))
        let unitNames = Dictionary(units.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let routerName = units.first { $0.role == .router }?.name
        var devices: [MACAddress: ClientDevice] = [:]

        for (key, f) in value.map ?? [:] {
            guard let mac = key.mac, f.map != nil else { continue }
            let connection: Connection = switch f["connection"]?.text {
            case "ethernet": .wired
            case "wireless": .wifi(nil)
            default: .unknown
            }
            // "peer" is only present for devices attached to a mesh point.
            let unit = f["peer"]?.mac.flatMap { unitNames[$0] } ?? routerName
            let host = f["host_name"]?.text
            devices[mac] = ClientDevice(
                id: mac, name: f["description"]?.text ?? host ?? "", hostName: host, ip: f["ip"]?.ip,
                connection: connection, unitName: unit)
            // Present only while the device is paused.
            devices[mac]?.isPaused = f["wan_paused"] == .bool(true)
        }

        for a in associations where !internalNetworks.contains(a.network) && !unitMACs.contains(a.mac) {
            var d = devices[a.mac] ?? ClientDevice(id: a.mac, name: "", connection: .unknown)
            if d.connection == .unknown || d.connection == .wifi(nil) { d.connection = .wifi(a.band) }
            // A device that moved to a cable can linger in the Wi-Fi list.
            if d.connection.isWiFi {
                d.network = networkName(a.network)
                d.signal = a.signal
                d.bytesFromDevice = a.fromDevice
                d.bytesToDevice = a.toDevice
                d.unitName = a.unit.flatMap { unitNames[$0] } ?? d.unitName ?? routerName
            }
            d.ip = d.ip ?? a.ip
            d.hostName = d.hostName ?? a.hostName
            if d.name.isEmpty { d.name = a.description ?? a.hostName ?? "" }
            devices[a.mac] = d
        }

        return devices.values
            .map { d in
                var d = d
                if d.name.isEmpty { d.name = d.mac.description }
                return d
            }
            .sorted { ($0.name.lowercased(), $0.mac) < ($1.name.lowercased(), $1.mac) }
    }

    /// GetPerformanceInfo: rx, tx, peak rx, peak tx, in kbit/s.
    static func throughput(_ value: WireValue) throws -> Throughput {
        guard let down = value[1]?.int, let up = value[2]?.int else {
            throw RouterError.protocolViolation("throughput")
        }
        return Throughput(downKbps: Int(down), upKbps: Int(up))
    }

    static func internet(_ value: WireValue) throws -> InternetStatus {
        guard value.map != nil else { throw RouterError.protocolViolation("internet status") }
        let health: InternetStatus.Health = switch value["inet_status"]?.int {
        case 1: .offline
        case 2: .limited
        case 3: .online
        default: .unknown
        }
        return InternetStatus(health: health,
                              detail: value["inet_reason_str"]?.text ?? value["inet_status_str"]?.text,
                              provider: value["local_isp"]?.text)
    }
}
