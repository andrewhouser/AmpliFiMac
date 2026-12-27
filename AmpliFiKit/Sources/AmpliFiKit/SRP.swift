// Ported from github.com/borud/amplifi (internal/srp), Apache License 2.0.
import CommonCrypto
import CryptoKit
import Foundation

/// The client side of the router's SRP-6a login. The password is never sent;
/// both sides prove they know it and end up with the same session key.
enum SRP {
    static let user = "admin"
    static let iterations: UInt32 = 42_000
    static let g = BigUInt(2)
    /// RFC 5054 2048-bit group.
    static let n = BigUInt(bytes: [UInt8](hex: """
        AC6BDB41 324A9A9B F166DE5E 1389582F AF72B665 1987EE07 FC319294 3DB56050
        A37329CB B4A099ED 8193E075 7767A13D D52312AB 4B03310D CD7F48A9 DA04FD50
        E8083969 EDB767B0 CF609517 9A163AB3 661A05FB D5FAAAE8 2918A996 2F0B93B8
        55F97993 EC975EEA A80D740A DBF4FF74 7359D041 D5C33EA7 1D281E44 6B14773B
        CA97B43A 23FB8016 76BD207A 436C6481 F1D2B907 8717461A 5B9D32E6 88F87748
        544523B5 24B0D57D 5EA77A27 75D2ECFA 032CFBDB F52FB378 61602790 04E57AE6
        AF874E73 03CE5329 9CCC041C 7BC308D8 2A5698F3 A8D0C382 71AE35F8 E9DBFBB6
        94B5C803 D89F7AE4 35DE236D 525F5475 9B65E372 FCD68EF2 0FA7111F 9E4AFF73
        """)!)
    static let k = hashInt(n.padded(to: 256), g.padded(to: 256))

    struct Response {
        let publicValue: BigUInt
        let evidence: BigUInt
        let expectedServerEvidence: BigUInt
        let sessionKey: [UInt8]
    }

    static func respond(password: String, salt: BigUInt, serverPublic b: BigUInt) throws -> Response {
        var random = SystemRandomNumberGenerator()
        let secret = BigUInt(limbs: (0..<8).map { _ in random.next() }) + BigUInt(1)
        return try respond(password: password, salt: salt, serverPublic: b, secret: secret)
    }

    static func respond(password: String, salt: BigUInt, serverPublic b: BigUInt, secret: BigUInt) throws -> Response {
        guard !(b % n).isZero else { throw RouterError.protocolViolation("invalid login challenge") }
        let a = g.power(secret, modulo: n)
        let u = hashInt(a.padded(to: 256), b.padded(to: 256))
        guard !u.isZero else { throw RouterError.protocolViolation("invalid login challenge") }
        let x = privateKey(password: password, salt: salt)
        // S = (B - k * g^x) ^ (a + u*x) mod N
        let kgx = k * g.power(x, modulo: n) % n
        let s = (b % n + n - kgx).power(secret + u * x, modulo: n)
        let key = hash(s.bytes)
        let m1 = clientEvidence(a: a, b: b, salt: salt, sessionKey: key)
        return Response(publicValue: a, evidence: m1,
                        expectedServerEvidence: hashInt(a.bytes, m1.bytes, key), sessionKey: key)
    }

    static func clientEvidence(a: BigUInt, b: BigUInt, salt: BigUInt, sessionKey: [UInt8]) -> BigUInt {
        let ng = zip(hash(n.bytes), hash(g.bytes)).map { $0 ^ $1 }
        return hashInt(ng, hash(Array(user.utf8)), salt.bytes, a.bytes, b.bytes, sessionKey)
    }

    /// x = H(salt || H(user ":" PBKDF2(password, salt)))
    static func privateKey(password: String, salt: BigUInt) -> BigUInt {
        let saltBytes = salt.bytes
        let pass = Array(password.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        pass.withUnsafeBytes { raw in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                     raw.bindMemory(to: CChar.self).baseAddress, pass.count,
                                     saltBytes, saltBytes.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), iterations,
                                     &derived, derived.count)
        }
        return hashInt(saltBytes, hash(Array((user + ":").utf8), derived))
    }

    static func hash(_ parts: [UInt8]...) -> [UInt8] { hash(parts) }

    static func hashInt(_ parts: [UInt8]...) -> BigUInt { BigUInt(bytes: hash(parts)) }

    private static func hash(_ parts: [[UInt8]]) -> [UInt8] {
        var h = SHA256()
        for p in parts { h.update(data: p) }
        return Array(h.finalize())
    }
}

extension [UInt8] {
    /// Parses hex, ignoring whitespace. Nil if it is malformed.
    init?(hex: String) {
        let digits = hex.filter { !$0.isWhitespace }.map(\.hexDigitValue)
        guard digits.count.isMultiple(of: 2), !digits.contains(nil) else { return nil }
        self = stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0]! << 4 | digits[$0 + 1]!) }
    }
}
