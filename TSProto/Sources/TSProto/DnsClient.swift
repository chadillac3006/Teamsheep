import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Looks up SRV records by asking public DNS resolvers over UDP (iOS has no simple call for SRV records).
/// Blocking: call it off the main thread.
public enum DnsClient {
    public static let resolvers = ["1.1.1.1", "8.8.8.8"]

    public static func srv(_ name: String) throws -> [ServerAddress.Srv] {
        var lastError = TSProtoError("No DNS answer")
        for resolver in resolvers {
            do { return try ask(resolver: resolver, name: name) } catch { lastError = TSProtoError("\(error)") }
        }
        throw lastError
    }

    static func ask(resolver: String, name: String, timeoutMs: Int32 = 2500) throws -> [ServerAddress.Srv] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        if fd < 0 { throw TSProtoError("No socket") }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(53).bigEndian
        addr.sin_addr.s_addr = inet_addr(resolver)
        let id = Int.random(in: 1...0xffff)
        let query = DnsMessage.srvQuery(name, id: id)
        let sent = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, query, query.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if sent != query.count { throw TSProtoError("DNS send failed") }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, timeoutMs) > 0 else { throw TSProtoError("DNS timed out") }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = recv(fd, &buf, buf.count, 0)
        if n < 12 { throw TSProtoError("DNS answer too short") }
        let msg = Array(buf[0..<n])
        guard Int(msg[0]) << 8 | Int(msg[1]) == id else { throw TSProtoError("DNS answer for another question") }
        // The answer code (low 4 bits of byte 3): 0 fine, 3 no such name (no records)
        let rcode = Int(msg[3]) & 0x0f
        if rcode == 3 { return [] }
        if rcode != 0 { throw TSProtoError("DNS error \(rcode)") }
        return try DnsMessage.parseSrv(msg)
    }
}
