import Foundation
import BigInt

/**
 The few Ed25519 point operations the newer handshake needs: decoding and encoding points, adding them, and
 multiplying by a scalar exactly as given (no clamping, top bit cleared). Plain big-number arithmetic; multiplying keeps
 its running point in extended coordinates (x = X/Z, y = Y/Z, T = XY/Z), so that only the end result needs a division:
 with one in every step a connection's keys took up to 12 seconds in a build without optimisation.
 */
public enum Ed25519 {
    private static let p: BigUInt = BigUInt(2).power(255) - 19
    private static let d: BigUInt = ((p - 121665) * BigUInt(121666).inverse(p)!) % p
    private static let sqrtM1: BigUInt = BigUInt(2).power((p - 1) / 4, modulus: p)

    /// A point in affine coordinates.
    public struct Point: Equatable {
        public let x: BigUInt
        public let y: BigUInt
    }

    private static let identity = Point(x: 0, y: 1)

    public static let base: Point = {
        let y = (BigUInt(4) * BigUInt(5).inverse(p)!) % p
        return try! decode(encodeY(y, xOdd: false))
    }()

    private static func fromLittleEndian(_ le: Bytes) -> BigUInt { BigUInt(Data(le.reversed())) }

    private static func encodeY(_ y: BigUInt, xOdd: Bool) -> Bytes {
        let be = Bytes(y.serialize())
        var out = Bytes(repeating: 0, count: 32)
        for i in 0..<min(32, be.count) { out[i] = be[be.count - 1 - i] }
        if xOdd { out[31] |= 0x80 }
        return out
    }

    public static func encode(_ point: Point) -> Bytes { encodeY(point.y, xOdd: point.x[bitAt: 0]) }

    public static func decode(_ bytes: Bytes) throws -> Point {
        guard bytes.count == 32 else { throw TSProtoError("An Ed25519 point is 32 bytes") }
        var le = bytes
        let sign = (le[31] >> 7) & 1
        le[31] &= 0x7f
        let y = fromLittleEndian(le)
        guard y < p else { throw TSProtoError("Not a valid point") }
        let y2 = (y * y) % p
        let u = (y2 + p - 1) % p
        let v = (d * y2 + 1) % p
        guard let vInverse = v.inverse(p) else { throw TSProtoError("Not a valid point") }
        let x2 = (u * vInverse) % p
        var x = x2.power((p + 3) / 8, modulus: p)
        if (x * x) % p != x2 { x = (x * sqrtM1) % p }
        guard (x * x) % p == x2 else { throw TSProtoError("Not a valid point") }
        if x == 0 && sign == 1 { throw TSProtoError("Not a valid point") }
        if x[bitAt: 0] != (sign == 1) { x = p - x }
        return Point(x: x, y: y)
    }

    public static func add(_ a: Point, _ b: Point) throws -> Point {
        let xx = (a.x * b.x) % p
        let yy = (a.y * b.y) % p
        let dxy = ((d * xx) % p * yy) % p
        guard let invX = ((1 + dxy) % p).inverse(p), let invY = ((1 + p - dxy) % p).inverse(p) else {
            throw TSProtoError("Not a valid point")
        }
        let x3 = ((a.x * b.y + a.y * b.x) % p * invX) % p
        let y3 = ((yy + xx) % p * invY) % p
        return Point(x: x3, y: y3)
    }

    /// A point as X, Y, Z, T with x = X/Z, y = Y/Z and T = XY/Z.
    private struct Extended {
        var x: BigUInt, y: BigUInt, z: BigUInt, t: BigUInt

        init(x: BigUInt, y: BigUInt, z: BigUInt, t: BigUInt) { self.x = x; self.y = y; self.z = z; self.t = t }
        init(_ point: Point) { self.init(x: point.x, y: point.y, z: 1, t: (point.x * point.y) % p) }

        private static func minus(_ a: BigUInt, _ b: BigUInt) -> BigUInt { (a + p - b) % p }

        /// Any two points, the same one too ("add-2008-hwcd-3").
        func plus(_ o: Extended) -> Extended {
            let a = (Extended.minus(y, x) * Extended.minus(o.y, o.x)) % p
            let b = ((y + x) * (o.y + o.x)) % p
            let c = ((t * o.t) % p * twoD) % p
            let d = (z * o.z * 2) % p
            let e = Extended.minus(b, a), f = Extended.minus(d, c), g = d + c, h = b + a
            return Extended(x: (e * f) % p, y: (g * h) % p, z: (f * g) % p, t: (e * h) % p)
        }

        func doubled() -> Extended {
            let a = (x * x) % p, b = (y * y) % p, c = (z * z * 2) % p
            let sum = x + y
            let e = Extended.minus((sum * sum) % p, (a + b) % p)
            let g = Extended.minus(b, a)
            let f = Extended.minus(g, c)
            let h = Extended.minus(0, (a + b) % p)
            return Extended(x: (e * f) % p, y: (g * h) % p, z: (f * g) % p, t: (e * h) % p)
        }

        var affine: Point? {
            guard let i = z.inverse(p) else { return nil }
            return Point(x: (x * i) % p, y: (y * i) % p)
        }
    }

    private static let twoD: BigUInt = (d * 2) % p

    /// [scalar] (32 bytes, little-endian, top bit cleared, not reduced) times [point].
    public static func scalarMul(_ scalar: Bytes, _ point: Point) throws -> Point {
        guard scalar.count == 32 else { throw TSProtoError("A scalar is 32 bytes") }
        var s = scalar
        s[31] &= 0x7f
        let k = fromLittleEndian(s)
        let step = Extended(point)
        var sum = Extended(identity)
        var i = k.bitWidth - 1
        while i >= 0 {
            sum = sum.doubled()
            if k[bitAt: i] { sum = sum.plus(step) }
            i -= 1
        }
        guard let result = sum.affine else { throw TSProtoError("Not a valid point") }
        guard result != identity else { throw TSProtoError("The result is the identity point") }
        return result
    }

    public static func scalarMul(_ scalar: Bytes, _ point: Bytes) throws -> Bytes {
        encode(try scalarMul(scalar, try decode(point)))
    }

    public static func scalarMulBase(_ scalar: Bytes) throws -> Bytes { encode(try scalarMul(scalar, base)) }

    public static func add(_ a: Bytes, _ b: Bytes) throws -> Bytes { encode(try add(try decode(a), try decode(b))) }
}
