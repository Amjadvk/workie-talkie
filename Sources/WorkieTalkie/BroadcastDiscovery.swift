import Foundation
import Darwin

/// Zero-config discovery that does NOT rely on Bonjour/mDNS multicast (which many
/// corporate Wi-Fi networks block). Instead each app periodically sends a small UDP
/// *broadcast* "hello" to the subnet, and learns peers from the hellos it receives.
///
/// Broadcast is a separate mechanism from multicast, so on networks that block mDNS
/// but allow subnet broadcast (common), teammates appear automatically — no IP typing.
final class BroadcastDiscovery {
    static let port: UInt16 = 50506

    /// Called with (ip, displayName) whenever a peer announces itself.
    var onPeer: ((String, String) -> Void)?

    private let queue = DispatchQueue(label: "workietalkie.broadcast")
    private var sendFD: Int32 = -1
    private var recvFD: Int32 = -1
    private var timer: DispatchSourceTimer?
    private var myToken = ""
    private var myName = ""

    func start(token: String, name: String) {
        myToken = token
        myName = name
        setupReceiver()
        setupSender()
    }

    /// Update the announced display name (token stays fixed for self-filtering).
    func updateName(_ name: String) {
        queue.async { [weak self] in self?.myName = name }
    }

    // MARK: - Sender

    private func setupSender() {
        sendFD = socket(AF_INET, SOCK_DGRAM, 0)
        guard sendFD >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(sendFD, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: 2.0)
        t.setEventHandler { [weak self] in self?.broadcast() }
        t.resume()
        timer = t
    }

    private func broadcast() {
        guard sendFD >= 0 else { return }
        let message = "WT1|\(myToken)|\(myName)"
        let bytes = Array(message.utf8)

        for target in broadcastTargets() {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = BroadcastDiscovery.port.bigEndian
            addr.sin_addr.s_addr = target
            let len = socklen_t(MemoryLayout<sockaddr_in>.size)
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    _ = bytes.withUnsafeBytes { raw in
                        sendto(sendFD, raw.baseAddress, bytes.count, 0, sa, len)
                    }
                }
            }
        }
    }

    /// Limited broadcast (255.255.255.255) plus a directed broadcast for each active
    /// IPv4 interface — the directed address is more likely to be delivered.
    private func broadcastTargets() -> [in_addr_t] {
        var targets: [in_addr_t] = [0xffff_ffff]
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0 else { return targets }
        defer { freeifaddrs(ifap) }

        var p = ifap
        while let cur = p {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
               (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0,
               (ifa.ifa_flags & UInt32(IFF_BROADCAST)) != 0,
               let netmask = ifa.ifa_netmask {
                let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                targets.append(ip | ~mask)   // directed broadcast (network byte order)
            }
            p = ifa.ifa_next
        }
        return targets
    }

    // MARK: - Receiver

    private func setupReceiver() {
        recvFD = socket(AF_INET, SOCK_DGRAM, 0)
        guard recvFD >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(recvFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(recvFD, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = BroadcastDiscovery.port.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY
        let len = socklen_t(MemoryLayout<sockaddr_in>.size)

        let ok = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(recvFD, $0, len) }
        }
        guard ok == 0 else { close(recvFD); recvFD = -1; return }

        // Blocking recvfrom loop on its own thread.
        Thread.detachNewThread { [weak self] in self?.receiveLoop() }
    }

    private func receiveLoop() {
        var buf = [UInt8](repeating: 0, count: 512)
        while recvFD >= 0 {
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { ptr -> Int in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(recvFD, &buf, buf.count, 0, sa, &fromLen)
                }
            }
            guard n > 0 else { continue }

            let message = String(decoding: buf[0..<n], as: UTF8.self)
            let parts = message.components(separatedBy: "|")
            guard parts.count >= 3, parts[0] == "WT1" else { continue }
            let token = parts[1], name = parts[2]
            if token == myToken { continue }   // that's us

            var sinAddr = from.sin_addr
            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &sinAddr, &ipBuf, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: ipBuf)

            DispatchQueue.main.async { [weak self] in self?.onPeer?(ip, name) }
        }
    }
}
