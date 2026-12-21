import Foundation
import Network

/// Handles everything on the wire:
///  - advertises this Mac as a Bonjour service (so peers can find us)
///  - browses for other Workie Talkie peers on the LAN
///  - receives audio/control datagrams on a fixed UDP port
///  - sends audio/control datagrams to selected peers over UDP
///
/// The listener binds a FIXED port so peers can also be reached directly by IP
/// on networks where Bonjour/mDNS multicast is blocked.
final class Networker {
    static let serviceType = "_workietalkie._udp"
    static let audioPort = NWEndpoint.Port(rawValue: 50505)!

    // Datagram type markers (first byte of every packet).
    static let talkStart: UInt8 = 0x01
    static let talkEnd:   UInt8 = 0x02
    static let hold:      UInt8 = 0x03   // receiver → sender: "you're pending my approval"
    static let accept:    UInt8 = 0x04   // receiver → sender: "go ahead"
    static let decline:   UInt8 = 0x05   // receiver → sender: "not now"
    static let knock:     UInt8 = 0x06   // "knock" — a nudge, no audio
    static let probe:     UInt8 = 0x07   // "anyone there?" unicast discovery ping
    static let probeReply:UInt8 = 0x08   // "yes, I'm <name>"
    // Heartbeats — two bytes instead of a flag so the trailing name parses uniformly.
    static let presenceFree: UInt8 = 0x09   // "I'm here and open to talk"
    static let presenceBusy: UInt8 = 0x0A   // "I'm here but in approval/meeting mode"
    // Group definitions, pushed by whoever owns the group to each of its members so
    // the group shows up on their side too. Both carry a record rather than a bare
    // name, so `onControl`'s trailing string is parsed by `PeerGroup`, not used as a
    // display name — see AppModel.handleControl, which intercepts these first.
    static let groupSync: UInt8 = 0x0B   // "here is a group you are in"
    static let groupDrop: UInt8 = 0x0C   // "that group is gone, or you are out of it"
    static let audio:     UInt8 = 0x10

    var onPeersChanged: (([Peer]) -> Void)?
    /// Fired (on main) when this Mac's addresses change — a Wi-Fi switch, VPN, or
    /// dock/undock. Everything network-shaped has to be rebuilt at that point.
    var onNetworkChange: (() -> Void)?
    /// (audio payload, remote endpoint)
    var onAudio: ((Data, NWEndpoint) -> Void)?
    /// (type, sender name if present, remote endpoint)
    var onControl: ((UInt8, String?, NWEndpoint) -> Void)?

    private let queue = DispatchQueue(label: "workietalkie.net")
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var incoming: [NWConnection] = []
    private var outgoing: [String: NWConnection] = [:]   // key = endpoint description
    private var myServiceName = ""
    private var pathMonitor: NWPathMonitor?
    /// Sorted list of our own IPv4 addresses, used to spot a real network change.
    private var addressSignature = ""

    func start(serviceName: String) {
        myServiceName = serviceName
        addressSignature = Networker.currentAddressSignature()
        startListener(serviceName)
        startBrowser()
        startPathMonitor()
    }

    // MARK: - Reacting to network changes

    private static func currentAddressSignature() -> String {
        localIPv4Addresses().sorted().joined(separator: ",")
    }

    /// Watch for the Mac moving between networks. `NWPathMonitor` fires often, so act
    /// only when our actual addresses change.
    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self = self else { return }
            let signature = Networker.currentAddressSignature()
            guard signature != self.addressSignature else { return }
            self.addressSignature = signature
            self.rebuildForNewNetwork()
        }
        monitor.start(queue: queue)
        pathMonitor = monitor
    }

    /// Tear down and re-create everything bound to the old interface. Cached
    /// connections in particular are dead after a Wi-Fi switch — they were created on
    /// an interface that no longer exists, so sends vanish silently and the app looks
    /// alive while reaching nobody.
    private func rebuildForNewNetwork() {
        for connection in outgoing.values { connection.cancel() }
        outgoing.removeAll()
        for connection in incoming { connection.cancel() }
        incoming.removeAll()

        listener?.cancel()
        listener = nil
        browser?.cancel()
        browser = nil

        startListener(myServiceName)
        startBrowser()

        DispatchQueue.main.async { [weak self] in self?.onNetworkChange?() }
    }

    // MARK: - Advertise + receive

    private func startListener(_ name: String) {
        do {
            let params = NWParameters.udp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: Networker.audioPort)
            listener.service = NWListener.Service(name: name, type: Networker.serviceType)
            listener.newConnectionHandler = { [weak self] conn in
                guard let self = self else { return }
                conn.start(queue: self.queue)
                self.incoming.append(conn)
                self.receive(on: conn)
            }
            // If the port is still winding down from a previous binding — which happens
            // when we rebuild after a Wi-Fi switch — the listener fails. Without a
            // retry the app would stay deaf until it was restarted.
            // Only `.failed` matters — cancellation is always something we asked for,
            // and reacting to it would tear down the replacement we just created.
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed = state { self?.retryListener(name) }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            NSLog("Workie Talkie listener error: \(error)")
            retryListener(name)
        }
    }

    /// Re-arm the listener shortly after a failure, backing off a little each time.
    private func retryListener(_ name: String, attempt: Int = 1) {
        guard attempt <= 8 else {
            NSLog("Workie Talkie: gave up rebinding the listener")
            return
        }
        listener?.cancel()
        listener = nil
        let delay = min(0.5 * Double(attempt), 3.0)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.listener == nil else { return }
            do {
                let params = NWParameters.udp
                params.allowLocalEndpointReuse = true
                let listener = try NWListener(using: params, on: Networker.audioPort)
                listener.service = NWListener.Service(name: name, type: Networker.serviceType)
                listener.newConnectionHandler = { [weak self] conn in
                    guard let self = self else { return }
                    conn.start(queue: self.queue)
                    self.incoming.append(conn)
                    self.receive(on: conn)
                }
                listener.start(queue: self.queue)
                self.listener = listener
            } catch {
                self.retryListener(name, attempt: attempt + 1)
            }
        }
    }

    private func receive(on conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self = self else { return }
            if let data = data, let first = data.first {
                if first == Networker.audio {
                    self.onAudio?(data.subdata(in: 1..<data.count), conn.endpoint)
                } else {
                    let name = data.count > 1
                        ? String(data: data.subdata(in: 1..<data.count), encoding: .utf8)
                        : nil
                    self.onControl?(first, name, conn.endpoint)
                }
            }
            if error == nil {
                self.receive(on: conn)   // keep listening for the next datagram
            }
        }
    }

    // MARK: - Discover peers (works when the network allows mDNS)

    private func startBrowser() {
        let params = NWParameters.udp
        let browser = NWBrowser(for: .bonjour(type: Networker.serviceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self = self else { return }
            var peers: [Peer] = []
            for result in results {
                if case let .service(name, _, _, _) = result.endpoint {
                    if name == self.myServiceName { continue }   // don't list ourselves
                    peers.append(Peer(id: "bonjour:\(name)",
                                      name: self.friendlyName(name),
                                      endpoint: result.endpoint))
                }
            }
            self.onPeersChanged?(peers)
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    /// Strips the "#abcd" uniqueness suffix from a raw service name.
    private func friendlyName(_ serviceName: String) -> String {
        if let i = serviceName.firstIndex(of: "#") { return String(serviceName[..<i]) }
        return serviceName
    }

    // MARK: - Send

    func send(_ payload: Data, to endpoints: [NWEndpoint]) {
        queue.async { [weak self] in
            guard let self = self else { return }
            for endpoint in endpoints {
                let key = "\(endpoint)"
                let conn: NWConnection
                if let existing = self.outgoing[key] {
                    conn = existing
                } else {
                    conn = NWConnection(to: endpoint, using: .udp)
                    conn.start(queue: self.queue)
                    self.outgoing[key] = conn
                }
                conn.send(content: payload, completion: .contentProcessed { _ in })
            }
        }
    }
}
