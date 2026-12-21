import Foundation

/// A named set of teammates you can reach with one click.
///
/// Groups are private: one exists only on the machine that made it and on the
/// machines of the people in it. There is no server and no directory, so the owner
/// pushes the definition to each member directly, and members keep what they were
/// sent. Nobody outside the membership ever learns the group exists.
struct PeerGroup: Identifiable, Equatable {
    let id: String              // UUID string, stable across renames
    var name: String
    var memberIPs: [String]
    /// Nil when this is our own group; otherwise the address it came from, so we
    /// know whose it is and that we may not edit it.
    var ownerIP: String?
    var ownerName: String

    var isMine: Bool { ownerIP == nil }

    // MARK: - Wire format
    //
    // Records are UTF-8 with unit separators, which keeps them inside the existing
    // "[type][UTF-8 payload]" control packet rather than needing a second encoding.
    //   senderName ␟ id ␟ name ␟ ip,ip,ip
    private static let sep = "\u{1F}"

    /// Encode for sending to a member. `senderName` matches every other control
    /// packet's trailing name so presence handling stays uniform.
    func payload(senderName: String) -> String {
        [senderName, id, name, memberIPs.joined(separator: ",")]
            .joined(separator: PeerGroup.sep)
    }

    /// Parse a record received from `ownerIP`. Returns nil if it is malformed —
    /// a stray packet must never be able to invent a group.
    static func parse(_ raw: String, from ownerIP: String) -> PeerGroup? {
        let parts = raw.components(separatedBy: sep)
        guard parts.count >= 4 else { return nil }
        let (sender, id, name) = (parts[0], parts[1], parts[2])
        guard !id.isEmpty, !name.isEmpty else { return nil }
        let ips = parts[3].components(separatedBy: ",").filter { !$0.isEmpty }
        return PeerGroup(id: id, name: name, memberIPs: ips,
                         ownerIP: ownerIP,
                         ownerName: sender.isEmpty ? ownerIP : sender)
    }

    /// Identifies a particular version of the membership. Used to tell a stale
    /// re-announcement of a group you left from the owner deliberately adding you
    /// back to it later.
    var membershipSignature: String { memberIPs.sorted().joined(separator: ",") }

    /// Just the id, for a drop message.
    static func parseID(_ raw: String) -> String? {
        let parts = raw.components(separatedBy: sep)
        guard parts.count >= 2, !parts[1].isEmpty else { return nil }
        return parts[1]
    }

    func dropPayload(senderName: String) -> String {
        [senderName, id].joined(separator: PeerGroup.sep)
    }

    // MARK: - Persistence

    /// Stored as plain dictionaries in UserDefaults — small, and it survives the
    /// struct gaining fields later without a migration.
    var stored: [String: String] {
        ["id": id, "name": name, "members": memberIPs.joined(separator: ","),
         "ownerIP": ownerIP ?? "", "ownerName": ownerName]
    }

    init(id: String = UUID().uuidString, name: String, memberIPs: [String],
         ownerIP: String? = nil, ownerName: String) {
        self.id = id
        self.name = name
        self.memberIPs = memberIPs
        self.ownerIP = ownerIP
        self.ownerName = ownerName
    }

    init?(stored d: [String: String]) {
        guard let id = d["id"], let name = d["name"] else { return nil }
        self.id = id
        self.name = name
        self.memberIPs = (d["members"] ?? "").components(separatedBy: ",").filter { !$0.isEmpty }
        let owner = d["ownerIP"] ?? ""
        self.ownerIP = owner.isEmpty ? nil : owner
        self.ownerName = d["ownerName"] ?? ""
    }
}
