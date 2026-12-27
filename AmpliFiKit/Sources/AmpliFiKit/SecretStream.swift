// Ported from github.com/borud/amplifi (internal/secretstream), Apache License 2.0,
// itself a port of libsodium's crypto_secretstream_xchacha20poly1305 (ISC).
// CryptoKit has neither raw ChaCha20 nor raw Poly1305, which this needs.

enum ChaCha20 {
    private static let constants: [UInt32] = [0x6170_7865, 0x3320_646e, 0x7962_2d32, 0x6b20_6574]

    static func block(key: [UInt8], counter: UInt32, nonce: [UInt8]) -> [UInt8] {
        let initial = constants + words(key) + [counter] + words(nonce)
        let mixed = rounds(initial)
        return zip(mixed, initial).flatMap { littleEndian($0 &+ $1) }
    }

    static func hChaCha20(key: [UInt8], nonce: some Collection<UInt8>) -> [UInt8] {
        let x = rounds(constants + words(key) + words(Array(nonce)))
        return (x[0..<4] + x[12..<16]).flatMap(littleEndian)
    }

    /// XORs data with the keystream, starting at the given block.
    static func xor(_ data: some Collection<UInt8>, key: [UInt8], nonce: [UInt8], counter: UInt32) -> [UInt8] {
        var out = Array(data)
        var block = counter
        for start in stride(from: 0, to: out.count, by: 64) {
            let stream = Self.block(key: key, counter: block, nonce: nonce)
            for i in start..<min(start + 64, out.count) { out[i] ^= stream[i - start] }
            block &+= 1
        }
        return out
    }

    private static func rounds(_ input: [UInt32]) -> [UInt32] {
        var x = input
        func quarter(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            x[a] = x[a] &+ x[b]; x[d] = rotate(x[d] ^ x[a], 16)
            x[c] = x[c] &+ x[d]; x[b] = rotate(x[b] ^ x[c], 12)
            x[a] = x[a] &+ x[b]; x[d] = rotate(x[d] ^ x[a], 8)
            x[c] = x[c] &+ x[d]; x[b] = rotate(x[b] ^ x[c], 7)
        }
        for _ in 0..<10 {
            quarter(0, 4, 8, 12); quarter(1, 5, 9, 13); quarter(2, 6, 10, 14); quarter(3, 7, 11, 15)
            quarter(0, 5, 10, 15); quarter(1, 6, 11, 12); quarter(2, 7, 8, 13); quarter(3, 4, 9, 14)
        }
        return x
    }

    private static func rotate(_ v: UInt32, _ n: UInt32) -> UInt32 { v << n | v >> (32 - n) }

    static func words(_ b: [UInt8]) -> [UInt32] {
        stride(from: 0, to: b.count, by: 4).map {
            UInt32(b[$0]) | UInt32(b[$0 + 1]) << 8 | UInt32(b[$0 + 2]) << 16 | UInt32(b[$0 + 3]) << 24
        }
    }

    static func littleEndian(_ v: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8),
         UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 24)]
    }
}

enum Poly1305 {
    /// One-time MAC, using five 26-bit limbs.
    static func mac(_ message: [UInt8], key: [UInt8]) -> [UInt8] {
        let k = ChaCha20.words(key).map(UInt64.init)
        let mask: UInt64 = 0x3ff_ffff
        let r0 = k[0] & 0x3ff_ffff
        let r1 = (k[0] >> 26 | k[1] << 6) & 0x3ff_ff03
        let r2 = (k[1] >> 20 | k[2] << 12) & 0x3ff_c0ff
        let r3 = (k[2] >> 14 | k[3] << 18) & 0x3f0_3fff
        let r4 = (k[3] >> 8) & 0x00f_ffff
        var h0: UInt64 = 0, h1: UInt64 = 0, h2: UInt64 = 0, h3: UInt64 = 0, h4: UInt64 = 0

        for start in stride(from: 0, to: message.count, by: 16) {
            var chunk = Array(message[start..<min(start + 16, message.count)])
            var high: UInt64 = 1 << 24
            if chunk.count < 16 {
                chunk.append(1)
                chunk += [UInt8](repeating: 0, count: 16 - chunk.count)
                high = 0
            }
            let t = ChaCha20.words(chunk).map(UInt64.init)
            h0 += t[0] & mask
            h1 += (t[0] >> 26 | t[1] << 6) & mask
            h2 += (t[1] >> 20 | t[2] << 12) & mask
            h3 += (t[2] >> 14 | t[3] << 18) & mask
            h4 += t[3] >> 8 | high

            let d0 = h0 * r0 + 5 * (h1 * r4 + h2 * r3 + h3 * r2 + h4 * r1)
            var d1 = h0 * r1 + h1 * r0 + 5 * (h2 * r4 + h3 * r3 + h4 * r2)
            var d2 = h0 * r2 + h1 * r1 + h2 * r0 + 5 * (h3 * r4 + h4 * r3)
            var d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + 5 * (h4 * r4)
            var d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0
            d1 += d0 >> 26; h0 = d0 & mask
            d2 += d1 >> 26; h1 = d1 & mask
            d3 += d2 >> 26; h2 = d2 & mask
            d4 += d3 >> 26; h3 = d3 & mask
            h0 += 5 * (d4 >> 26); h4 = d4 & mask
            h1 += h0 >> 26; h0 &= mask
        }

        // Carry fully, then subtract p if h >= p.
        h2 += h1 >> 26; h1 &= mask
        h3 += h2 >> 26; h2 &= mask
        h4 += h3 >> 26; h3 &= mask
        h0 += 5 * (h4 >> 26); h4 &= mask
        h1 += h0 >> 26; h0 &= mask
        var g0 = h0 + 5
        var g1 = h1 + (g0 >> 26); g0 &= mask
        var g2 = h2 + (g1 >> 26); g1 &= mask
        var g3 = h3 + (g2 >> 26); g2 &= mask
        var g4 = h4 + (g3 >> 26); g3 &= mask
        if g4 >> 26 != 0 {
            g4 &= mask
            (h0, h1, h2, h3, h4) = (g0, g1, g2, g3, g4)
        }

        let words = [h0 | h1 << 26, h1 >> 6 | h2 << 20, h2 >> 12 | h3 << 14, h3 >> 18 | h4 << 8]
        var carry: UInt64 = 0
        return zip(words, k[4..<8]).flatMap { word, pad in
            carry = (word & 0xffff_ffff) + pad + (carry >> 32)
            return ChaCha20.littleEndian(UInt32(truncatingIfNeeded: carry))
        }
    }
}

/// One direction of an encrypted session.
struct SecretStream {
    static let headerLength = 24
    static let overhead = 17
    static let rekeyTag: UInt8 = 0x02

    private var key: [UInt8]
    private var counter: UInt32 = 1
    private var inonce: [UInt8]

    init(key: [UInt8], header: some Collection<UInt8>) {
        precondition(key.count == 32 && header.count == Self.headerLength)
        self.key = ChaCha20.hChaCha20(key: key, nonce: header.prefix(16))
        inonce = Array(header.dropFirst(16))
    }

    private var nonce: [UInt8] { ChaCha20.littleEndian(counter) + inonce }

    mutating func seal(_ message: [UInt8], additionalData: [UInt8], tag: UInt8 = 0) -> [UInt8] {
        let block = ChaCha20.xor([tag] + [UInt8](repeating: 0, count: 63), key: key, nonce: nonce, counter: 1)
        let body = ChaCha20.xor(message, key: key, nonce: nonce, counter: 2)
        let mac = authenticate(block: block, body: body, additionalData: additionalData)
        advance(mac: mac, tag: tag)
        return [block[0]] + body + mac
    }

    /// Returns nil, leaving the stream unchanged, if the frame is not authentic.
    mutating func open(_ frame: [UInt8], additionalData: [UInt8]) -> (message: [UInt8], tag: UInt8)? {
        guard frame.count >= Self.overhead else { return nil }
        var block = ChaCha20.xor([frame[0]] + [UInt8](repeating: 0, count: 63), key: key, nonce: nonce, counter: 1)
        let tag = block[0]
        block[0] = frame[0]
        let body = Array(frame[1..<(frame.count - 16)])
        let mac = authenticate(block: block, body: body, additionalData: additionalData)
        guard zip(mac, frame.suffix(16)).reduce(UInt8(0), { $0 | $1.0 ^ $1.1 }) == 0 else { return nil }
        let message = ChaCha20.xor(body, key: key, nonce: nonce, counter: 2)
        advance(mac: mac, tag: tag)
        return (message, tag)
    }

    private func authenticate(block: [UInt8], body: [UInt8], additionalData: [UInt8]) -> [UInt8] {
        func zeros(_ n: Int) -> [UInt8] { [UInt8](repeating: 0, count: n & 15) }
        func length(_ n: Int) -> [UInt8] { ChaCha20.littleEndian(UInt32(n)) + [0, 0, 0, 0] }
        // libsodium really does pad the body by (length & 15), not up to a multiple of 16.
        let input = additionalData + zeros(16 - additionalData.count) + block + body + zeros(body.count)
            + length(additionalData.count) + length(64 + body.count)
        return Poly1305.mac(input, key: Array(ChaCha20.block(key: key, counter: 0, nonce: nonce).prefix(32)))
    }

    private mutating func advance(mac: [UInt8], tag: UInt8) {
        for i in 0..<8 { inonce[i] ^= mac[i] }
        counter &+= 1
        if tag & Self.rekeyTag != 0 || counter == 0 {
            let next = ChaCha20.xor(key + inonce, key: key, nonce: nonce, counter: 0)
            key = Array(next[0..<32])
            inonce = Array(next[32..<40])
            counter = 1
        }
    }
}

/// The router's framing: a version byte, the stream header on the first frame
/// of each direction, then the sealed message.
struct FrameCipher {
    private static let version: UInt8 = 0x01
    private let key: [UInt8]
    private var outgoing: SecretStream?
    private var incoming: SecretStream?

    init(key: [UInt8]) { self.key = key }

    mutating func seal(_ message: [UInt8]) -> [UInt8] {
        var frame = [Self.version]
        if outgoing == nil {
            let header = (0..<SecretStream.headerLength).map { _ in UInt8.random(in: .min ... .max) }
            outgoing = SecretStream(key: key, header: header)
            frame += header
        }
        return frame + outgoing!.seal(message, additionalData: [Self.version])
    }

    mutating func open(_ frame: [UInt8]) throws -> [UInt8] {
        guard frame.first == Self.version else { throw RouterError.protocolViolation("unknown frame version") }
        var body = Array(frame.dropFirst())
        if incoming == nil {
            guard body.count >= SecretStream.headerLength else { throw RouterError.protocolViolation("short frame") }
            incoming = SecretStream(key: key, header: body.prefix(SecretStream.headerLength))
            body.removeFirst(SecretStream.headerLength)
        }
        guard let (message, tag) = incoming!.open(body, additionalData: [Self.version]), tag == 0 else {
            throw RouterError.protocolViolation("a message failed authentication")
        }
        return message
    }
}
