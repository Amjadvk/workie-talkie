import Foundation
import Darwin

/// Finds teammates by sending a unicast UDP "probe" to every address on the local
/// subnet. This works on corporate Wi-Fi that blocks both mDNS multicast and subnet
/// broadcast, because plain unicast between clients is normally still allowed —
/// which is exactly the path the voice audio already uses.
///
/// Whoever is running Workie Talkie answers with a `probeReply` carrying their name.
/// Every IPv4 address this Mac answers on, plus loopback — used to keep the app from
/// discovering itself and listing "you" as a teammate.
func localIPv4Addresses() -> Set<String> {
    var ips: Set<String> = ["127.0.0.1", "0.0.0.0", "::1"]
    var ifap: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifap) == 0 else { return ips }
    defer { freeifaddrs(ifap) }

    var p = ifap
    while let cur = p {
        let ifa = cur.pointee
        if let addr = ifa.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET) {
            var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &sin, &buf, socklen_t(INET_ADDRSTRLEN))
            ips.insert(String(cString: buf))
        }
        p = ifa.ifa_next
    }
    return ips
}

final class SubnetScanner {
    /// Called on the scanner's queue when a sweep finishes (all probes sent).
    var onFinished: (() -> Void)?

    private let queue = DispatchQueue(label: "workietalkie.scan")
    private(set) var isScanning = false

    /// Sweep the local /24 (up to 254 hosts) with a probe packet.
    /// `payload` is the full datagram to send (type byte + our name).
    func scan(payload: Data, port: UInt16) {
        queue.async { [weak self] in
            guard let self = self, !self.isScanning else { return }
            self.isScanning = true
            defer {
                self.isScanning = false
                DispatchQueue.main.async { self.onFinished?() }
            }

            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { return }
            defer { close(fd) }

            let bytes = [UInt8](payload)
            for base in self.localIPv4Bases() {
                for host in 1...254 {
                    var addr = sockaddr_in()
                    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    addr.sin_family = sa_family_t(AF_INET)
                    addr.sin_port = port.bigEndian
                    // base holds the first three octets; the host octet is the high
                    // byte in network byte order.
                    addr.sin_addr.s_addr = base | (in_addr_t(host) << 24)

                    let len = socklen_t(MemoryLayout<sockaddr_in>.size)
                    withUnsafePointer(to: &addr) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                            _ = bytes.withUnsafeBytes { raw in
                                sendto(fd, raw.baseAddress, bytes.count, 0, sa, len)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Network portion (/24) of each active IPv4 interface, in network byte order.
    private func localIPv4Bases() -> [in_addr_t] {
        var bases: [in_addr_t] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0 else { return bases }
        defer { freeifaddrs(ifap) }

        var p = ifap
        while let cur = p {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr,
               addr.pointee.sa_family == sa_family_t(AF_INET),
               (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0,
               (ifa.ifa_flags & UInt32(IFF_UP)) != 0 {
                let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let base = ip & 0x00ff_ffff        // keep first three octets (network byte order)
                if !bases.contains(base) { bases.append(base) }
            }
            p = ifa.ifa_next
        }
        return bases
    }
}
