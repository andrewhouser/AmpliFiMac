import Foundation
@testable import AmpliFiKit

/// The router's side of the SRP exchange.
struct SRPServer {
    let salt: BigUInt
    let secret: BigUInt
    let verifier: BigUInt
    let publicValue: BigUInt

    init(password: String, salt: BigUInt, secret: BigUInt) {
        self.salt = salt
        self.secret = secret
        verifier = SRP.g.power(SRP.privateKey(password: password, salt: salt), modulo: SRP.n)
        publicValue = (SRP.k * verifier + SRP.g.power(secret, modulo: SRP.n)) % SRP.n
    }

    func sessionKey(clientPublic a: BigUInt) -> [UInt8] {
        let u = SRP.hashInt(a.padded(to: 256), publicValue.padded(to: 256))
        let s = (a * verifier.power(u, modulo: SRP.n)).power(secret, modulo: SRP.n)
        return SRP.hash(s.bytes)
    }
}

/// An in-memory router speaking the real protocol.
final class FakeRouter: Transport, @unchecked Sendable {
    enum Reply {
        case json(String)
        case msgpack([UInt8])
        case refused
        case silence
        /// An event the router volunteers first, then the reply.
        case afterEvent(String)
        case garbage
    }

    private let lock = NSLock()
    private let server = SRPServer(password: "secret", salt: BigUInt(0x1234_5678), secret: BigUInt(0xbeef))
    private var replies: [String: Reply]
    private var clientPublic = BigUInt(0)
    private var cipher: FrameCipher?
    private(set) var requests: [String] = []
    private(set) var rawFrames: [Frame] = []
    var lieAboutEvidence = false
    /// Handles calls ahead of the fixed replies.
    var handler: ((String, WireValue) -> Reply?)?
    private let stream: AsyncThrowingStream<Frame, Error>
    private let output: AsyncThrowingStream<Frame, Error>.Continuation
    private var iterator: AsyncThrowingStream<Frame, Error>.AsyncIterator

    init(_ replies: [String: Reply] = [:]) {
        self.replies = replies
        (stream, output) = AsyncThrowingStream.makeStream()
        iterator = stream.makeAsyncIterator()
    }

    func open() async throws {}
    func close() { output.finish(throwing: RouterError.disconnected) }

    func receive() async throws -> Frame {
        guard let frame = try await iterator.next() else { throw RouterError.disconnected }
        return frame
    }

    func send(_ frame: Frame) {
        lock.withLock {
            rawFrames.append(frame)
            let body: [UInt8] = switch frame {
            case .text(let b): b
            case .binary(let b): try! cipher!.open(b)
            }
            handle(try! WireValue(json: Data(body)))
        }
    }

    private func handle(_ m: WireValue) {
        let id = m["seqId"]!.int!
        let iface = m["iface"]!.text!.replacingOccurrences(of: "com.ubnt.UnifiHome.", with: "")
        let name = "\(iface).\((m["method"] ?? m["property"])!.text!)"
        requests.append(name)
        if name == "Auth.SrpServerAuth" { return authenticate(m["payload"]!["value"]!, id: id) }
        switch handler?(name, m["payload"]?["value"] ?? .null) ?? replies[name] ?? .refused {
        case .json(let j): respond(id, #"{"value":\#(j)}"#)
        case .msgpack(let b): respond(id, #"{"msgpack":"\#(Data(b).base64EncodedString())"}"#)
        case .refused: respond(id, #"{"error":{"code":-3,"msg":"no such method"}}"#)
        case .silence: break
        case .afterEvent(let j):
            emit(#"{"type":"signal","iface":"x","signal":"Changed","payload":{"value":1}}"#)
            respond(id, #"{"value":\#(j)}"#)
        case .garbage: output.yield(.binary([1, 2, 3]))
        }
    }

    private func authenticate(_ v: WireValue, id: Int64) {
        func b64(_ n: BigUInt) -> String { Data(n.bytes).base64EncodedString() }
        guard let a = v["A"]?.text else {
            return respond(id, #"{"value":{"s":"\#(b64(server.salt))","B":"\#(b64(server.publicValue))","caps":1}}"#)
        }
        clientPublic = BigUInt(bytes: Data(base64Encoded: a)!)
        let key = server.sessionKey(clientPublic: clientPublic)
        let m1 = SRP.clientEvidence(a: clientPublic, b: server.publicValue, salt: server.salt, sessionKey: key)
        guard v["M"]?.text == b64(m1) else { return respond(id, #"{"error":{"code":-1,"msg":"auth"}}"#) }
        let m2 = lieAboutEvidence ? BigUInt(1) : SRP.hashInt(clientPublic.bytes, m1.bytes, key)
        respond(id, #"{"value":{"HAMK":"\#(b64(m2))"}}"#)
        cipher = FrameCipher(key: key)
    }

    private func respond(_ id: Int64, _ payload: String) {
        emit(#"{"type":"response","iface":"x","seqId":\#(id),"payload":\#(payload)}"#)
    }

    private func emit(_ json: String) {
        let body = Array(json.utf8)
        output.yield(cipher == nil ? .text(body) : .binary(cipher!.seal(body)))
    }
}

/// Builds msgpack fixtures in the shapes the router uses.
enum Pack {
    static func bin(_ b: [UInt8]) -> [UInt8] { [0xc4, UInt8(b.count)] + b }
    static func str(_ s: String) -> [UInt8] { [0xa0 | UInt8(s.utf8.count)] + Array(s.utf8) }
    static func int(_ i: Int) -> [UInt8] {
        switch i {
        case 0...127: [UInt8(i)]
        case -128 ..< 0: [0xd0, UInt8(bitPattern: Int8(i))]
        default: [0xce] + withUnsafeBytes(of: UInt32(i).bigEndian, Array.init)
        }
    }
    static func array(_ a: [UInt8]...) -> [UInt8] { [0x90 | UInt8(a.count)] + a.flatMap(\.self) }
    static func map(_ m: ([UInt8], [UInt8])...) -> [UInt8] { [0x80 | UInt8(m.count)] + m.flatMap { $0.0 + $0.1 } }
}
