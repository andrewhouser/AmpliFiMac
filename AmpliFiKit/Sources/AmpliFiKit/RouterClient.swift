import Foundation

/// Typed, read-only access to a router.
public struct RouterClient: Sendable {
    private let session: RouterSession

    public init(session: RouterSession) { self.session = session }

    public static func signIn(host: String, password: String) async throws -> RouterClient {
        guard let transport = WebSocketTransport(host: host) else {
            throw RouterError.unreachable("“\(host)” isn’t a valid address.")
        }
        return RouterClient(session: try await .signIn(transport: transport, password: password))
    }

    public func close() async { await session.close() }

    public func throughput() async throws -> Throughput {
        try Parse.throughput(await session.call(.performance))
    }

    public func internet() async throws -> InternetStatus {
        try Parse.internet(await session.call(.internetCheck))
    }

    /// Every unit in the mesh, the router first. Units that are registered but
    /// not connected are included as offline.
    public func units(host: String, discovered: [DiscoveredUnit] = []) async throws -> [MeshUnit] {
        var units: [MACAddress: MeshUnit] = [:]
        for u in Parse.registeredUnits(try await optional(.registeredUnits)) { units[u.id] = u }
        for var peer in Parse.peers(try await session.call(.peers)) {
            peer.model = units[peer.id]?.model
            units[peer.id] = peer
        }

        let routerIP = IPv4Address(host)
        let routerID = units.values.first { $0.role == .router }?.id
            ?? discovered.first { $0.ip == routerIP || $0.isRouter }?.id
        if let routerID {
            var router = units[routerID]
                ?? MeshUnit(id: routerID, name: "Router", role: .router, isOnline: true)
            router.role = .router
            router.isOnline = true
            router.ip = router.ip ?? routerIP
            router.backhaulBand = nil
            router.backhaulSignal = nil
            router.name = (try? await session.property(.friendlyName))?.text ?? router.name
            router.uptime = (try? await session.property(.uptime))?.int.map { .seconds($0) } ?? router.uptime
            router.firmware = try await optional(.firmwareInfo)[2]?.text
            units[routerID] = router
        }

        for d in discovered {
            guard var unit = units[d.id] else { continue }
            unit.model = unit.model ?? d.model
            unit.firmware = d.firmware ?? unit.firmware
            unit.ip = unit.ip ?? d.ip
            unit.uptime = unit.uptime ?? d.uptime
            units[d.id] = unit
        }
        return units.values.sorted {
            ($0.role == .router ? 0 : 1, $0.name.lowercased()) < ($1.role == .router ? 0 : 1, $1.name.lowercased())
        }
    }

    public func clients(units: [MeshUnit]) async throws -> [ClientDevice] {
        let list = try await session.call(.clients)
        return try Parse.clients(list, associations: Parse.associations(await wifiClients()), units: units)
    }

    /// Firmware differs in whether the mesh-wide call or the per-unit one works.
    private func wifiClients() async throws -> WireValue {
        do { return try await session.call(.wifiClients) }
        catch RouterError.refused { return try await optional(.wifiClientsThisUnit) }
    }

    private func optional(_ call: ReadCall) async throws -> WireValue {
        do { return try await session.call(call) } catch RouterError.refused { return .null }
    }

    /// The structure of every reply, with names, addresses and text removed,
    /// for working out what a firmware version sends.
    public func diagnostics() async throws -> String {
        var out = "AmpliFi reply structure. Text, addresses and names are removed.\n"
        for call in ReadCall.allCases {
            out += "\n\(call.rawValue)\n"
            do { out += Diagnostics.outline(try await session.call(call)) }
            catch let RouterError.refused(code, _) { out += "  refused (\(code))\n" }
        }
        for property in ReadProperty.allCases {
            out += "\n\(property.rawValue)\n"
            do { out += Diagnostics.outline(try await session.property(property)) }
            catch let RouterError.refused(code, _) { out += "  refused (\(code))\n" }
        }
        return out
    }
}

enum Diagnostics {
    static func outline(_ value: WireValue, indent: Int = 1) -> String {
        let pad = String(repeating: "  ", count: indent)
        switch value {
        case .map(let m):
            let lines = m.map { key, v in (label(key), v) }.sorted { $0.0 < $1.0 }
            return lines.isEmpty ? pad + "{}\n" : lines.map { key, v in
                isScalar(v) ? "\(pad)\(key): \(scalar(v))\n" : "\(pad)\(key):\n" + outline(v, indent: indent + 1)
            }.joined()
        case .array(let a):
            return a.isEmpty ? pad + "[]\n" : a.enumerated().map { i, v in
                isScalar(v) ? "\(pad)[\(i)]: \(scalar(v))\n" : "\(pad)[\(i)]:\n" + outline(v, indent: indent + 1)
            }.joined()
        default: return pad + scalar(value) + "\n"
        }
    }

    private static func isScalar(_ v: WireValue) -> Bool { v.map == nil && v.array == nil }

    /// Field names are lowercase identifiers; any other key could identify something.
    private static func label(_ key: WireValue) -> String {
        if let i = key.int { return "\(i)" }
        // Checked before MACs, since any six-letter name could be six raw bytes.
        if let t = key.text, t.count <= 32, t.first?.isLowercase == true,
           t.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") }) { return t }
        return key.mac != nil ? "<mac>" : "<key>"
    }

    private static func scalar(_ v: WireValue) -> String {
        switch v {
        case .null: "null"
        case .bool(let b): "\(b)"
        case .int(let i): "int \(i)"
        case .double(let d): "double \(d)"
        case .string(let s): "text(\(s.count))"
        case .binary(let b): "binary(\(b.count))"
        default: ""
        }
    }
}
