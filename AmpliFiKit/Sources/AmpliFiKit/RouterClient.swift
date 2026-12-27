import Foundation

/// Typed access to a router.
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

    /// Starts the router's own speed test; follow it with `speedTest()`.
    public func startSpeedTest() async throws { try await session.write(.startSpeedTest) }

    /// The running speed test, or the last one.
    public func speedTest() async throws -> SpeedTest { try Parse.speedTest(await session.call(.speedTestStatus)) }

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

    /// Names a device, keeping its other settings, then checks that the router
    /// stored it. Alien 4.0.8 keeps names in the access control device table.
    public func rename(_ mac: MACAddress, to name: String) async throws {
        let before = try await accessEntry(mac)
        var fields = before?.fields ?? [:]
        fields[.string("name")] = .string(name)
        let key = before?.key ?? .string(mac.description)
        try await session.write(before == nil ? .addAccessDevice : .modifyAccessDevice, [key: .map(fields)])
        let after = try await accessEntry(mac)?.fields ?? [:]
        guard fields.allSatisfy({ after[$0.key] == $0.value }) else {
            throw RouterError.refused(code: 0, message: "the new name was not stored correctly")
        }
    }

    private func accessEntry(_ mac: MACAddress) async throws -> (key: WireValue, fields: [WireValue: WireValue])? {
        let table = try await session.call(.accessDevices)
        // Writing on top of a table that could not be read might lose settings.
        guard table == .null || table.map != nil else { throw RouterError.protocolViolation("device names") }
        return table.map?.first { $0.key.mac == mac }.map { ($0.key, $0.value.map ?? [:]) }
    }

    /// Blocks or restores a device's internet access. The local network still works.
    public func setPaused(_ mac: MACAddress, _ paused: Bool) async throws {
        try await session.write(.pauseClient, [.string("mac"): .string(mac.description), .string("pause"): .bool(paused)])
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
    /// Describes a value. Entries keyed by address are merged into one, with
    /// how many of them have each field.
    static func outline(_ value: WireValue, indent: Int = 1) -> String { outline(merging: [value], indent: indent) }

    private static func outline(merging values: [WireValue], indent: Int) -> String {
        let pad = String(repeating: "  ", count: indent)
        var out = ""
        let scalars = values.filter { $0.map == nil && $0.array == nil }
        if !scalars.isEmpty { out += pad + scalar(scalars) + "\n" }

        let maps = values.compactMap(\.map)
        var fields: [String: [WireValue]] = [:]
        for (key, v) in maps.joined() { fields[label(key), default: []].append(v) }
        if !maps.isEmpty && fields.isEmpty { out += pad + "{}\n" }

        let arrays = values.compactMap(\.array)
        for (i, v) in arrays.flatMap({ $0.enumerated() }) { fields["[\(i)]", default: []].append(v) }
        if !arrays.isEmpty && arrays.allSatisfy(\.isEmpty) { out += pad + "[]\n" }

        for (name, found) in fields.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
            let count = found.count == 1 && values.count == 1 ? "" : " (\(found.count))"
            let nested = outline(merging: found, indent: indent + 1)
            let isLeaf = found.allSatisfy { $0.map == nil && $0.array == nil }
            out += "\(pad)\(name)\(count):" + (isLeaf ? " " + nested.drop { $0 == " " } : "\n" + nested)
        }
        return out
    }

    /// Field names are lowercase identifiers; any other key could identify something.
    private static func label(_ key: WireValue) -> String {
        if let i = key.int { return "\(i)" }
        // Checked before MACs, since any six-letter name could be six raw bytes.
        if let t = key.text, t.count <= 32, t.first?.isLowercase == true,
           t.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") }) { return t }
        return key.mac != nil ? "<mac>" : "<key>"
    }

    private static func scalar(_ values: [WireValue]) -> String {
        var kinds: Set<String> = []
        for v in values {
            switch v {
            case .null: kinds.insert("null")
            case .bool(let b): kinds.insert("\(b)")
            case .string(let s): kinds.insert(s.isEmpty ? "empty text" : "text")
            case .binary(let b): kinds.insert("binary(\(b.count))")
            case .double: kinds.insert("double")
            case .int, .array, .map: break
            }
        }
        let ints = values.compactMap { if case .int(let i) = $0 { i } else { nil } }
        if let low = ints.min(), let high = ints.max() { kinds.insert(low == high ? "int \(low)" : "int \(low) to \(high)") }
        return kinds.sorted().joined(separator: ", ")
    }
}
