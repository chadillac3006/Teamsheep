import Foundation
import Darwin

/// The road for screen pictures from the broadcast extension (which iOS runs as a separate process while the
/// screen is recorded) to the app: a local socket on this phone only. Each picture is a 16-byte header
/// ("TSF1", width, height, byte count; all little endian) and then the picture as NV12 (the luma plane, then the
/// interleaved chroma plane), tightly packed.
enum FrameBridge {
    static let port: UInt16 = 48731
    static let magic: UInt32 = 0x3146_5354 // "TSF1"
    static let maxBytes = 1280 * 1280 * 3 / 2 * 2

    static func header(width: Int, height: Int, count: Int) -> [UInt8] {
        var out = [UInt8]()
        for v in [magic, UInt32(width), UInt32(height), UInt32(count)] {
            out += [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
        }
        return out
    }

    static func parseHeader(_ b: [UInt8]) -> (width: Int, height: Int, count: Int)? {
        guard b.count == 16 else { return nil }
        func u(_ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
        guard u(0) == magic else { return nil }
        let w = Int(u(4)), h = Int(u(8)), n = Int(u(12))
        guard w > 0, h > 0, w <= 4096, h <= 4096, w % 2 == 0, h % 2 == 0, n == w * h * 3 / 2, n <= maxBytes else { return nil }
        return (w, h, n)
    }

    /// Writes all of [bytes]; false when the other end is gone.
    static func writeAll(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let n = Darwin.send(fd, bytes.baseAddress! + sent, bytes.count - sent, 0)
            if n <= 0 { return false }
            sent += n
        }
        return true
    }

    /// Reads exactly [count] bytes into [into]; false at the end of the connection.
    static func readAll(_ fd: Int32, _ into: UnsafeMutableRawPointer, _ count: Int) -> Bool {
        var got = 0
        while got < count {
            let n = Darwin.recv(fd, into + got, count - got, 0)
            if n <= 0 { return false }
            got += n
        }
        return true
    }

    static func loopbackAddress() -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return a
    }
}
