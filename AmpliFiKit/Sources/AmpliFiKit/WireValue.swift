import Foundation

/// A value from the router, which mixes JSON and msgpack freely.
public enum WireValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case binary([UInt8])
    case array([WireValue])
    case map([WireValue: WireValue])

    /// Looks up a msgpack option code, which may arrive as an integer or as text.
    subscript(code: Int64) -> WireValue? { map?[.int(code)] ?? map?[.string(String(code))] }
    subscript(key: String) -> WireValue? { map?[.string(key)] }

    var map: [WireValue: WireValue]? { if case .map(let m) = self { m } else { nil } }
    var array: [WireValue]? { if case .array(let a) = self { a } else { nil } }

    var int: Int64? {
        switch self {
        case .int(let i): i
        case .double(let d): Int64(exactly: d.rounded())
        case .string(let s): Int64(s)
        default: nil
        }
    }

    /// Non-empty text, whichever of msgpack's str and bin it came as.
    var text: String? {
        switch self {
        case .string(let s): s.isEmpty ? nil : s
        case .binary(let b): String(bytes: b, encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 }
        default: nil
        }
    }

    var mac: MACAddress? {
        switch self {
        case .binary(let b): MACAddress(bytes: b)
        // Six raw bytes that happen to be printable can arrive as text.
        case .string(let s): MACAddress(s) ?? MACAddress(bytes: Array(s.utf8))
        default: nil
        }
    }

    var ip: IPv4Address? {
        switch self {
        case .binary(let b): IPv4Address(bytes: b)
        case .string(let s): IPv4Address(s) ?? IPv4Address(bytes: Array(s.utf8))
        default: nil
        }
    }

    /// Some methods answer with JSON inside a string.
    var unwrappingJSON: WireValue {
        guard let text, let first = text.first, "{[".contains(first),
              let parsed = try? WireValue(json: Data(text.utf8)) else { return self }
        return parsed
    }
}

// MARK: - JSON

extension WireValue: Codable {
    public init(json: Data) throws { self = try JSONDecoder().decode(WireValue.self, from: json) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([WireValue].self) { self = .array(v) }
        else {
            let m = try c.decode([String: WireValue].self)
            self = .map(Dictionary(uniqueKeysWithValues: m.map { (.string($0.key), $0.value) }))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .binary(let v): try c.encode(Data(v).base64EncodedString())
        case .array(let v): try c.encode(v)
        case .map(let m):
            let pairs = m.compactMap { k, v in k.text.map { ($0, v) } ?? k.int.map { (String($0), v) } }
            try c.encode(Dictionary(pairs, uniquingKeysWith: { a, _ in a }))
        }
    }
}

// MARK: - msgpack

extension WireValue {
    public init(msgpack bytes: [UInt8]) throws {
        var reader = MsgpackReader(bytes: bytes)
        self = try reader.value()
    }
}

private struct MsgpackReader {
    let bytes: [UInt8]
    var offset = 0
    var depth = 0

    mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
        guard n <= bytes.count - offset else { throw RouterError.protocolViolation("truncated msgpack") }
        defer { offset += n }
        return bytes[offset..<(offset + n)]
    }

    mutating func unsigned(_ n: Int) throws -> UInt64 { try take(n).reduce(0) { $0 << 8 | UInt64($1) } }

    mutating func signed(_ n: Int) throws -> WireValue {
        let shift = UInt64(64 - 8 * n)
        return .int(Int64(bitPattern: try unsigned(n) << shift) >> Int64(shift))
    }

    mutating func value() throws -> WireValue {
        let c = try take(1).first!
        switch c {
        case 0x00...0x7f: return .int(Int64(c))
        case 0x80...0x8f: return try map(Int(c & 0x0f))
        case 0x90...0x9f: return try array(Int(c & 0x0f))
        case 0xa0...0xbf: return try string(Int(c & 0x1f))
        case 0xc0: return .null
        case 0xc2, 0xc3: return .bool(c == 0xc3)
        case 0xc4...0xc6: return .binary(Array(try take(Int(unsigned(1 << Int(c - 0xc4))))))
        case 0xc7...0xc9:
            let n = Int(try unsigned(1 << Int(c - 0xc7)))
            return .binary(Array(try take(n + 1).dropFirst()))
        case 0xca: return .double(Double(Float(bitPattern: UInt32(try unsigned(4)))))
        case 0xcb: return .double(Double(bitPattern: try unsigned(8)))
        case 0xcc...0xcf: return .int(Int64(clamping: try unsigned(1 << Int(c - 0xcc))))
        case 0xd0...0xd3: return try signed(1 << Int(c - 0xd0))
        case 0xd4...0xd8: return .binary(Array(try take((1 << Int(c - 0xd4)) + 1).dropFirst()))
        case 0xd9...0xdb: return try string(Int(unsigned(1 << Int(c - 0xd9))))
        case 0xdc, 0xdd: return try array(Int(unsigned(c == 0xdc ? 2 : 4)))
        case 0xde, 0xdf: return try map(Int(unsigned(c == 0xde ? 2 : 4)))
        case 0xe0...0xff: return .int(Int64(Int8(bitPattern: c)))
        default: throw RouterError.protocolViolation("invalid msgpack")
        }
    }

    mutating func string(_ n: Int) throws -> WireValue {
        let raw = Array(try take(n))
        return String(bytes: raw, encoding: .utf8).map(WireValue.string) ?? .binary(raw)
    }

    mutating func nested<T>(_ body: (inout Self) throws -> T) throws -> T {
        guard depth < 64 else { throw RouterError.protocolViolation("msgpack nested too deeply") }
        depth += 1
        defer { depth -= 1 }
        return try body(&self)
    }

    mutating func array(_ n: Int) throws -> WireValue {
        try nested { r in
            var out: [WireValue] = []
            for _ in 0..<n { out.append(try r.value()) }
            return .array(out)
        }
    }

    mutating func map(_ n: Int) throws -> WireValue {
        try nested { r in
            var out: [WireValue: WireValue] = [:]
            for _ in 0..<n {
                let key = try r.value()
                out[key] = try r.value()
            }
            return .map(out)
        }
    }
}
