/// Just enough unsigned big-integer arithmetic for a 2048-bit SRP exchange.
/// Limbs are little-endian and never have trailing zeros.
struct BigUInt: Equatable, Sendable {
    private(set) var limbs: [UInt32]

    init(_ value: UInt32) { limbs = value == 0 ? [] : [value] }

    init(limbs: [UInt32]) {
        self.limbs = limbs
        while self.limbs.last == 0 { self.limbs.removeLast() }
    }

    init(bytes: some Collection<UInt8>) {
        var limbs = [UInt32](repeating: 0, count: (bytes.count + 3) / 4)
        for (i, byte) in bytes.reversed().enumerated() {
            limbs[i / 4] |= UInt32(byte) << UInt32(8 * (i % 4))
        }
        self.init(limbs: limbs)
    }

    var isZero: Bool { limbs.isEmpty }

    var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return limbs.count * 32 - top.leadingZeroBitCount
    }

    /// Minimal big-endian encoding.
    var bytes: [UInt8] {
        var out = limbs.reversed().flatMap { l in
            [UInt8(truncatingIfNeeded: l >> 24), UInt8(truncatingIfNeeded: l >> 16),
             UInt8(truncatingIfNeeded: l >> 8), UInt8(truncatingIfNeeded: l)]
        }
        out.removeFirst(out.firstIndex { $0 != 0 } ?? out.count)
        return out
    }

    func padded(to count: Int) -> [UInt8] {
        let b = bytes
        return b.count >= count ? b : [UInt8](repeating: 0, count: count - b.count) + b
    }

    func bit(_ i: Int) -> Bool { limbs[i / 32] >> UInt32(i % 32) & 1 == 1 }

    static func < (a: Self, b: Self) -> Bool {
        if a.limbs.count != b.limbs.count { return a.limbs.count < b.limbs.count }
        for i in a.limbs.indices.reversed() where a.limbs[i] != b.limbs[i] {
            return a.limbs[i] < b.limbs[i]
        }
        return false
    }

    static func + (a: Self, b: Self) -> Self {
        var out: [UInt32] = []
        out.reserveCapacity(max(a.limbs.count, b.limbs.count) + 1)
        var carry: UInt64 = 0
        for i in 0..<max(a.limbs.count, b.limbs.count) {
            carry += UInt64(i < a.limbs.count ? a.limbs[i] : 0) + UInt64(i < b.limbs.count ? b.limbs[i] : 0)
            out.append(UInt32(truncatingIfNeeded: carry))
            carry >>= 32
        }
        out.append(UInt32(carry))
        return Self(limbs: out)
    }

    /// Requires a >= b.
    static func - (a: Self, b: Self) -> Self {
        precondition(!(a < b))
        var out = a.limbs
        var borrow: Int64 = 0
        for i in out.indices {
            var d = Int64(out[i]) - borrow - Int64(i < b.limbs.count ? b.limbs[i] : 0)
            borrow = d < 0 ? 1 : 0
            if d < 0 { d += 1 << 32 }
            out[i] = UInt32(d)
        }
        return Self(limbs: out)
    }

    static func * (a: Self, b: Self) -> Self {
        guard !a.isZero, !b.isZero else { return Self(0) }
        var out = [UInt32](repeating: 0, count: a.limbs.count + b.limbs.count)
        for i in a.limbs.indices {
            var carry: UInt64 = 0
            for j in b.limbs.indices {
                carry += UInt64(a.limbs[i]) * UInt64(b.limbs[j]) + UInt64(out[i + j])
                out[i + j] = UInt32(truncatingIfNeeded: carry)
                carry >>= 32
            }
            out[i + b.limbs.count] = UInt32(carry)
        }
        return Self(limbs: out)
    }

    /// Remainder by Knuth's Algorithm D.
    static func % (a: Self, m: Self) -> Self {
        precondition(!m.isZero)
        if a < m { return a }
        let n = m.limbs.count
        if n == 1 {
            let r = a.limbs.reversed().reduce(UInt64(0)) { ($0 << 32 | UInt64($1)) % UInt64(m.limbs[0]) }
            return Self(UInt32(r))
        }
        let shift = UInt32(m.limbs[n - 1].leadingZeroBitCount)
        let v = shifted(m.limbs, left: shift)
        var u = shifted(a.limbs, left: shift, extra: true)
        let base: UInt64 = 1 << 32
        for j in stride(from: u.count - n - 1, through: 0, by: -1) {
            let top = UInt64(u[j + n]) << 32 | UInt64(u[j + n - 1])
            var q = top / UInt64(v[n - 1])
            var r = top % UInt64(v[n - 1])
            while q >= base || q * UInt64(v[n - 2]) > (r << 32 | UInt64(u[j + n - 2])) {
                q -= 1
                r += UInt64(v[n - 1])
                if r >= base { break }
            }
            var borrow: Int64 = 0
            var carry: UInt64 = 0
            for i in 0..<n {
                carry += q * UInt64(v[i])
                let d = Int64(u[i + j]) - borrow - Int64(carry & 0xffff_ffff)
                u[i + j] = UInt32(truncatingIfNeeded: d)
                borrow = d < 0 ? 1 : 0
                carry >>= 32
            }
            let d = Int64(u[j + n]) - borrow - Int64(carry)
            u[j + n] = UInt32(truncatingIfNeeded: d)
            if d < 0 {
                var c: UInt64 = 0
                for i in 0..<n {
                    c += UInt64(u[i + j]) + UInt64(v[i])
                    u[i + j] = UInt32(truncatingIfNeeded: c)
                    c >>= 32
                }
                u[j + n] = u[j + n] &+ UInt32(c)
            }
        }
        var rem = Array(u[0..<n])
        if shift > 0 {
            for i in 0..<n {
                rem[i] = rem[i] >> shift | (i + 1 < n ? rem[i + 1] << (32 - shift) : 0)
            }
        }
        return Self(limbs: rem)
    }

    private static func shifted(_ x: [UInt32], left s: UInt32, extra: Bool = false) -> [UInt32] {
        var out: [UInt32] = []
        var carry: UInt32 = 0
        for l in x {
            out.append(l << s | carry)
            carry = s == 0 ? 0 : l >> (32 - s)
        }
        if extra { out.append(carry) }
        return out
    }

    func power(_ exponent: Self, modulo m: Self) -> Self {
        var result = Self(1)
        let base = self % m
        for i in stride(from: exponent.bitWidth - 1, through: 0, by: -1) {
            result = result * result % m
            if exponent.bit(i) { result = result * base % m }
        }
        return result
    }
}
