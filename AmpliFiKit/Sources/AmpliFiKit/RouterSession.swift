import Foundation

/// The calls that only read.
enum ReadCall: String, CaseIterable, Sendable {
    case boardInfo = "Device.GetSystemBoardInfo"
    case firmwareInfo = "Device.GetFirmwareInfo"
    case performance = "Device.GetPerformanceInfo"
    case internetCheck = "Device.InetCheck"
    case peers = "ClusterNode.GetPeerList"
    case registeredUnits = "ClusterNode.GetRegisteredNodeList"
    case clients = "ClusterNode.GetClientInfo"
    case clientCustomInfo = "ClusterNode.GetClientCustomInfo"
    case accessDevices = "Device.GetScheduledAccessControlDevices"
    case accessProfiles = "Device.GetScheduledAccessControlProfiles"
    case speedTestStatus = "Device.SpeedTestGetStatus"
    case wifiClients = "ClusterNode.GetWifiClientInfo"
    case wifiClientsThisUnit = "Device.GetWifiClientInfo"

    var interface: String { String(rawValue.split(separator: ".")[0]) }
    var method: String { String(rawValue.split(separator: ".")[1]) }

    var payload: [String: WireValue] {
        switch self {
        case .clientCustomInfo, .accessDevices, .accessProfiles: ["value": .map([:])]
        // msgpack [nil, nil]
        case .wifiClients, .wifiClientsThisUnit: ["msgpack": .string(Data([0x92, 0xc0, 0xc0]).base64EncodedString())]
        default: ["msgpack": .string("")]
        }
    }
}

/// The calls that change something. Together with `ReadCall`, this is
/// everything the library can send; add nothing here casually.
enum WriteCall: String, CaseIterable, Sendable {
    case addAccessDevice = "Device.AddScheduledAccessControlDevices"
    case modifyAccessDevice = "Device.ModifyScheduledAccessControlDevices"
    case pauseClient = "ClusterNode.SetWanClientPause"
    /// Changes no setting, but uses the internet connection for a while.
    case startSpeedTest = "Device.SpeedTestRun"

    var interface: String { String(rawValue.split(separator: ".")[0]) }
    var method: String { String(rawValue.split(separator: ".")[1]) }
}

enum ReadProperty: String, CaseIterable, Sendable {
    case friendlyName = "Device.FriendlyName"
    case uptime = "Unsecure.Uptime"

    var interface: String { String(rawValue.split(separator: ".")[0]) }
    var name: String { String(rawValue.split(separator: ".")[1]) }
}

/// A signed-in connection to one AmpliFi unit.
public actor RouterSession {
    private static let prefix = "com.ubnt.UnifiHome."

    private struct Request: Encodable {
        var type = "call"
        let iface: String
        let seqId: Int
        var method: String?
        var property: String?
        var payload: [String: WireValue]?
    }

    private let transport: any Transport
    private let timeout: Duration
    private var cipher: FrameCipher?
    private var nextSequence = 0
    private var waiting: [Int: CheckedContinuation<WireValue, Error>] = [:]
    private var reader: Task<Void, Never>?
    private var failure: RouterError?

    private init(transport: any Transport, timeout: Duration) {
        self.transport = transport
        self.timeout = timeout
    }

    public static func signIn(transport: any Transport, password: String,
                              timeout: Duration = .seconds(15)) async throws -> RouterSession {
        try await transport.open()
        let session = RouterSession(transport: transport, timeout: timeout)
        await session.startReading()
        do {
            try await session.logIn(password: password)
        } catch {
            await session.close()
            throw error
        }
        return session
    }

    public func close() { fail(.disconnected) }

    func call(_ call: ReadCall) async throws -> WireValue {
        let payload = try await send(Request(
            iface: Self.prefix + call.interface, seqId: takeSequence(), method: call.method,
            payload: call.payload))
        return try Self.result(in: payload)
    }

    func write(_ call: WriteCall, _ value: [WireValue: WireValue]? = nil) async throws {
        let payload = try await send(Request(
            iface: Self.prefix + call.interface, seqId: takeSequence(), method: call.method,
            payload: value.map { ["value": .map($0)] } ?? ["msgpack": .string("")]))
        if try Self.result(in: payload) == .bool(false) {
            throw RouterError.refused(code: 0, message: "the change was not accepted")
        }
    }

    func property(_ property: ReadProperty) async throws -> WireValue {
        let payload = try await send(Request(
            type: "getProperty", iface: Self.prefix + property.interface, seqId: takeSequence(),
            property: property.name))
        return try Self.result(in: payload)
    }

    // MARK: Login

    private func logIn(password: String) async throws {
        let challenge = try await authenticate(["user": .string(SRP.user), "caps": .int(1)])
        let response = try SRP.respond(password: password, salt: Self.number("s", in: challenge),
                                       serverPublic: Self.number("B", in: challenge))
        let reply: WireValue
        do {
            reply = try await authenticate([
                "A": .string(Data(response.publicValue.bytes).base64EncodedString()),
                "M": .string(Data(response.evidence.bytes).base64EncodedString()),
            ])
        } catch RouterError.refused {
            throw RouterError.wrongPassword
        }
        guard try Self.number("HAMK", in: reply) == response.expectedServerEvidence else {
            throw RouterError.protocolViolation("it could not prove it knows the password")
        }
        cipher = FrameCipher(key: response.sessionKey)
    }

    private func authenticate(_ value: [String: WireValue]) async throws -> WireValue {
        let map = Dictionary(uniqueKeysWithValues: value.map { (WireValue.string($0.key), $0.value) })
        let payload = try await send(Request(iface: Self.prefix + "Auth", seqId: takeSequence(),
                                             method: "SrpServerAuth", payload: ["value": .map(map)]))
        guard let result = payload["value"] else { throw RouterError.protocolViolation("empty login reply") }
        return result
    }

    private static func number(_ key: String, in value: WireValue) throws -> BigUInt {
        guard let text = value[key]?.text,
              let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw RouterError.protocolViolation("login reply without \(key)")
        }
        return BigUInt(bytes: data)
    }

    // MARK: Messages

    private func takeSequence() -> Int {
        defer { nextSequence += 1 }
        return nextSequence
    }

    private func send(_ request: Request) async throws -> WireValue {
        if let failure { throw failure }
        let body = Array(try JSONEncoder().encode(request))
        let id = request.seqId
        let timer = Task { [timeout] in
            try await Task.sleep(for: timeout)
            self.expire(id)
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { done in
            waiting[id] = done
            if cipher == nil {
                transport.send(.text(body))
            } else {
                transport.send(.binary(cipher!.seal(body)))
            }
        }
    }

    /// A lost reply leaves the session in doubt, so it is dropped entirely.
    private func expire(_ id: Int) {
        if waiting[id] != nil { fail(.timedOut) }
    }

    private func fail(_ error: RouterError) {
        if failure == nil { failure = error }
        reader?.cancel()
        transport.close()
        let abandoned = waiting.values
        waiting = [:]
        for done in abandoned { done.resume(throwing: error) }
    }

    private func startReading() {
        reader = Task { [weak self, transport] in
            while !Task.isCancelled {
                do {
                    let frame = try await transport.receive()
                    guard let self else { return }
                    try await self.handle(frame)
                } catch {
                    await self?.fail(error as? RouterError ?? .disconnected)
                    return
                }
            }
        }
    }

    private func handle(_ frame: Frame) throws {
        let body: [UInt8]
        switch (frame, cipher != nil) {
        case (.text(let bytes), false): body = bytes
        case (.binary(let bytes), true): body = try cipher!.open(bytes)
        default: throw RouterError.protocolViolation("wrong kind of frame")
        }
        guard let message = try? WireValue(json: Data(body)) else {
            throw RouterError.protocolViolation("invalid JSON")
        }
        // Everything else is an event, which this version does not use.
        guard message["type"]?.text == "response", let id = message["seqId"]?.int,
              let done = waiting.removeValue(forKey: Int(id)) else { return }
        let payload = message["payload"] ?? .map([:])
        if let error = payload["error"], error.map != nil {
            done.resume(throwing: RouterError.refused(code: Int(error["code"]?.int ?? 0),
                                                      message: error["msg"]?.text ?? "unknown error"))
        } else {
            done.resume(returning: payload)
        }
    }

    private static func result(in payload: WireValue) throws -> WireValue {
        if let value = payload["value"] { return value.unwrappingJSON }
        guard let text = payload["msgpack"]?.text else { return .null }
        guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw RouterError.protocolViolation("invalid base64")
        }
        return try WireValue(msgpack: Array(data)).unwrappingJSON
    }
}
