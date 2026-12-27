import Testing
@testable import AmpliFiKit

/// Known answers from the test suite of github.com/borud/amplifi (Apache 2.0);
/// the stream vector was produced by libsodium itself.
struct CryptoTests {
    static let password = "correct horse battery staple"
    static let salt = BigUInt(bytes: [UInt8](hex: "0badf00ddeadbeef")!)

    @Test func bigIntegerDivision() {
        // Includes operands that exercise the rare "add back" step.
        let cases: [(String, String)] = [
            ("ffffffffffffffffffffffffffffffff", "0100000001"),
            ("7fffffff800000010000000000000000", "800000008000000200000005"),
            ("800000000000000000000003", "200000000000000000000001"),
            ("00", "03"), ("ffffffffffffffff", "07"),
        ]
        for (a, m) in cases {
            let a = BigUInt(bytes: [UInt8](hex: a.count % 2 == 0 ? a : "0" + a)!)
            let m = BigUInt(bytes: [UInt8](hex: m)!)
            #expect(a % m == slowRemainder(a, m))
        }
        var random = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let a = BigUInt(limbs: (0..<8).map { _ in Bool.random() ? random.next() : .max })
            let m = BigUInt(limbs: (0..<4).map { _ in Bool.random() ? random.next() : 0 }) + BigUInt(1)
            #expect(a % m == slowRemainder(a, m))
        }
    }

    private func slowRemainder(_ a: BigUInt, _ m: BigUInt) -> BigUInt {
        var r = BigUInt(0)
        for i in stride(from: a.bitWidth - 1, through: 0, by: -1) {
            r = r + r + BigUInt(a.bit(i) ? 1 : 0)
            if !(r < m) { r = r - m }
        }
        return r
    }

    @Test func passwordDerivation() {
        #expect(SRP.privateKey(password: Self.password, salt: Self.salt).bytes
            == [UInt8](hex: "cfff2201b9187dabfdb5e7958c456152f38c673db3639e03a0979d6bf35b86eb"))
    }

    @Test(arguments: [
        (0, "9674a89fed95b1f170ee75d5df8284555e63e1196836eac9c542622b2a11bf69",
         "bbde15955811d2aeffe781949a6a7985ffa863bec1f666adf9bb46e156d9cfe5",
         "57c17c2ffe7ad65b941d45293bce8f55c0d82aaa4ce271792add50dccda487ee"),
        // The shared secret here is a byte short, which catches wrong padding.
        (32, "acb6bc03a026be59a91adedcee8d2b079aa2c96c2ebf9338b6e2faeb964ae280",
         "cb7ce8dc221e9370271717d2acd090c2e04ba0291334d6dfc1e78e48a310bbf7",
         "ebe1212765a91dbfcb1b4d31d52402b31ea4ce60100e2ec72e97b687af10f70d"),
    ])
    func loginKnownAnswers(offset: UInt32, evidence: String, serverEvidence: String, key: String) throws {
        let server = SRPServer(password: Self.password, salt: Self.salt, secret: BigUInt(0x5eed))
        let a = BigUInt(bytes: [UInt8](hex: "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08")!)
        let r = try SRP.respond(password: Self.password, salt: Self.salt,
                                serverPublic: server.publicValue, secret: a + BigUInt(offset))
        #expect(r.evidence.bytes == [UInt8](hex: evidence))
        #expect(r.expectedServerEvidence.bytes == [UInt8](hex: serverEvidence))
        #expect(r.sessionKey == [UInt8](hex: key))
    }

    @Test func rejectsZeroChallenge() {
        for b in [BigUInt(0), SRP.n, SRP.n + SRP.n] {
            #expect(throws: RouterError.self) {
                try SRP.respond(password: "x", salt: Self.salt, serverPublic: b)
            }
        }
    }

    static let messages = ["", "hello", #"{"type":"call","iface":"com.ubnt.UnifiHome.Device","seqId":2,"method":"GetSystemBoardInfo","payload":{"msgpack":""}}"#, "after rekey"]
    static let tags: [UInt8] = [0, 0, SecretStream.rekeyTag, 0]
    static let header = [UInt8](hex: "c03cc43291a53d7cd3e19809da0cb5e6ed7487fc43ffe7dc")!
    static let frames = [
        "343e63e1bb4ab263c843d759179d038c5d",
        "cda07c102b202f7d618fed16cb5242772c597510fb1b",
        "ba4e2be204c718ba3f5152f0752a963266721d1fafcacbb37a7066a010ea5f04386dc965a1d6564a9836f9c4bb7eccf94c5c03b30158979dd2ae73f88756b9ca1a946ab2e6799858100e1bc360ffd77130493a7058e6ed1a366f0b854dc205aeb724b1ac861b4070e611e395b343ad4816112502992ebca644c8569fa1fac228e060038d06",
        "f90d65ce358dfa8d2facaef075a98d9b733fc2de1d85fcb3c594b30f",
    ]

    @Test func matchesLibsodium() {
        let key = [UInt8](repeating: 0x42, count: 32)
        var sender = SecretStream(key: key, header: Self.header)
        var receiver = SecretStream(key: key, header: Self.header)
        for (i, text) in Self.messages.enumerated() {
            let frame = [UInt8](hex: Self.frames[i])!
            #expect(sender.seal(Array(text.utf8), additionalData: [1], tag: Self.tags[i]) == frame)
            let opened = receiver.open(frame, additionalData: [1])
            #expect(opened?.message == Array(text.utf8))
            #expect(opened?.tag == Self.tags[i])
        }
    }

    @Test func poly1305KnownAnswer() {
        // RFC 8439, section 2.5.2.
        let key = [UInt8](hex: "85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b")!
        #expect(Poly1305.mac(Array("Cryptographic Forum Research Group".utf8), key: key)
            == [UInt8](hex: "a8061dc1305136c6c22b8baf0c0127a9"))
        // RFC 8439, appendix A.3, vectors 7 and 10: carries around the modulus.
        let one = [UInt8](hex: "0100000000000000000000000000000000000000000000000000000000000000")!
        #expect(Poly1305.mac([UInt8](hex: "fffffffffffffffffffffffffffffffff0ffffffffffffffffffffffffffffff11000000000000000000000000000000")!, key: one)
            == [UInt8](hex: "05000000000000000000000000000000"))
    }

    @Test func rejectsTampering() throws {
        let key = [UInt8](repeating: 7, count: 32)
        var tx = FrameCipher(key: key), rx = FrameCipher(key: key)
        let first = tx.seal(Array("hello".utf8))
        for i in [0, 25, 27, first.count - 1] {
            var bad = first
            bad[i] ^= 1
            var fresh = FrameCipher(key: key)
            #expect(throws: RouterError.self) { try fresh.open(bad) }
        }
        #expect(try rx.open(first) == Array("hello".utf8))
        #expect(try rx.open(tx.seal(Array("again".utf8))) == Array("again".utf8))
        #expect(throws: RouterError.self) { try rx.open([]) }
    }
}
