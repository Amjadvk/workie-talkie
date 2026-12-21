import SwiftUI
import AppKit

/// The menu-bar panel. Laid out identity-first: who you are, who you can reach, and
/// one large key to talk. Every colour comes from `Theme`, so the whole thing
/// re-skins without a view knowing which palette is on.
struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var newIP = ""
    @State private var newName = ""
    @State private var showAddForm = false
    /// Row actions stay hidden until the pointer is over a row, so the resting list
    /// is names and presence rather than a column of repeated buttons.
    @State private var hoveredRow: String?

    private var theme: Theme { model.theme }

    var body: some View {
        screen
            .background(themeBackground)
            .animation(.easeOut(duration: 0.16), value: model.isTalking)
    }

    // MARK: - Screens

    /// Settings is a second screen in the same popover rather than a window, so it
    /// reads as a continuation of the panel — and every theme change is previewed
    /// live simply because you are still looking at the app.
    @ViewBuilder
    private var screen: some View {
        switch model.screen {
        case .team:
            panel.transition(.move(edge: .leading))
        case .settings:
            SettingsPanel().transition(.move(edge: .trailing))
        case .groupEditor(let id):
            GroupEditor(editing: id).transition(.move(edge: .trailing))
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            identityBar

            if model.approvalActive || !model.pendingRequests.isEmpty {
                VStack(spacing: 6) {
                    if model.approvalActive { approvalBanner }
                    ForEach(model.pendingRequests) { requestRow($0) }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

            broadcastCard
                .padding(.horizontal, 12)

            directory

            if showAddForm {
                addByIP
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            if !model.discoveredPeers.isEmpty {
                discoverySection
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
            }

            talkDeck
        }
        .frame(width: 320)
    }

    /// Custom palettes paint their own background; System leaves the popover's
    /// material alone so it keeps the standard translucency.
    @ViewBuilder
    private var themeBackground: some View {
        if let bg = theme.background {
            bg.ignoresSafeArea()
        } else {
            Color.clear
        }
    }

    // MARK: - Identity bar

    /// One row that answers "who am I here?" and holds the window's own controls.
    /// It replaces the old title row plus the "You: …" line below it.
    private var identityBar: some View {
        HStack(spacing: 9) {
            Avatar(name: model.myName, theme: theme, size: 30, presence: nil)
                .overlay(
                    Circle().stroke(theme.accent.opacity(0.55), lineWidth: 1.5)
                        .padding(-2.5)
                )

            VStack(alignment: .leading, spacing: 0) {
                Text(model.myName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Text("WORKIE TALKIE")
                    .font(.system(size: 8.5, weight: .semibold))
                    .kerning(1.2)
                    .foregroundColor(theme.tertiaryText)
            }

            Spacer(minLength: 6)

            if model.isReceiving {
                receivingPill
            }

            IconButton(symbol: "gearshape.fill", theme: theme, help: "Settings") {
                model.show(.settings)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private var receivingPill: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform").font(.system(size: 9, weight: .bold))
            Text("Receiving").font(.system(size: 10, weight: .semibold))
        }
        .foregroundColor(theme.presence(.available))
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(
            Capsule().fill(theme.presence(.available).opacity(0.15))
        )
    }

    // MARK: - Everyone

    /// Broadcast is a different act from calling one person, so it gets its own card
    /// above the list rather than sitting in it looking like a teammate.
    private var broadcastCard: some View {
        let selected = model.target == .everyone
        return HStack(spacing: 10) {
            ZStack {
                Circle().fill(selected ? theme.accent.opacity(0.9) : theme.surface)
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(selected ? theme.onAccent : theme.secondaryText)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("Everyone")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text(reachSummary)
                    .font(.system(size: 10.5))
                    .foregroundColor(model.onlineCount > 0 ? theme.presence(.available)
                                                           : theme.tertiaryText)
            }

            Spacer(minLength: 4)

            if !model.peers.isEmpty {
                IconButton(symbol: "hand.wave.fill", theme: theme,
                           help: "Knock everyone on the team") {
                    model.knockEveryone()
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? theme.selectionFill : theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(selected ? theme.selectionStroke : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.target = .everyone }
    }

    // MARK: - Groups

    /// Groups sit between Everyone and the team: they are ways of reaching several
    /// people at once, which is what Everyone is, rather than another person.
    private var groupsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("GROUPS")
                    .font(.system(size: 9.5, weight: .bold)).kerning(0.8)
                    .foregroundColor(theme.tertiaryText)
                Spacer()
                IconButton(symbol: "plus", theme: theme, help: "Make a group") {
                    model.show(.groupEditor(nil))
                }
                .disabled(model.peers.isEmpty)
                .opacity(model.peers.isEmpty ? 0.35 : 1)
            }

            if model.groups.isEmpty {
                Text("Reach several people with one press.")
                    .font(.system(size: 10.5))
                    .foregroundColor(theme.tertiaryText)
                    .padding(.vertical, 2)
            } else {
                ForEach(model.orderedGroups) { groupRow($0) }
            }
        }
    }

    private func groupRow(_ group: PeerGroup) -> some View {
        let selected = model.target == .group(group.id)
        let online = model.onlineCount(in: group)
        let hovered = hoveredRow == "group:\(group.id)"

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? theme.accent.opacity(0.9) : theme.surface)
                Image(systemName: "person.2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(selected ? theme.onAccent : theme.secondaryText)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 0) {
                Text(group.name)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Text(groupSubtitle(group, online: online))
                    .font(.system(size: 10))
                    .foregroundColor(online > 0 ? theme.presence(.available) : theme.tertiaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if hovered || selected {
                IconButton(symbol: "hand.wave.fill", theme: theme,
                           help: "Knock everyone in \(group.name)") {
                    model.knockGroup(group)
                }
                Menu {
                    if group.isMine {
                        Button("Edit group…") { model.show(.groupEditor(group.id)) }
                        Divider()
                        Button("Delete “\(group.name)”…", role: .destructive) {
                            confirmDeleteGroup(group)
                        }
                    } else {
                        Text("Made by \(group.ownerName)")
                        Divider()
                        Button("Leave “\(group.name)”…", role: .destructive) {
                            confirmDeleteGroup(group)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.secondaryText)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 22, height: 22)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? theme.selectionFill : (hovered ? theme.surface : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(selected ? theme.selectionStroke : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.target = .group(group.id) }
        .onHover { inside in
            let key = "group:\(group.id)"
            hoveredRow = inside ? key : (hoveredRow == key ? nil : hoveredRow)
        }
    }

    private func groupSubtitle(_ group: PeerGroup, online: Int) -> String {
        let total = model.memberCount(of: group)
        let counts = "\(online) of \(total) online"
        return group.isMine ? counts : "\(counts) · from \(group.ownerName)"
    }

    private func confirmDeleteGroup(_ group: PeerGroup) {
        let alert = NSAlert()
        alert.messageText = group.isMine ? "Delete “\(group.name)”?" : "Leave “\(group.name)”?"
        alert.informativeText = group.isMine
            ? "It will disappear for everyone in it. Your teammates themselves are not affected."
            : "It will disappear from your panel. \(group.ownerName) can add you back."
        alert.alertStyle = .warning
        alert.addButton(withTitle: group.isMine ? "Delete" : "Leave")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            model.deleteGroup(group)
        }
    }

    private var reachSummary: String {
        if model.peers.isEmpty { return "No teammates yet" }
        return "\(model.onlineCount) of \(model.peers.count) online"
    }

    // MARK: - Team

    private var teamHeader: some View {
        HStack(spacing: 6) {
            Text("TEAM")
                .font(.system(size: 9.5, weight: .bold))
                .kerning(0.8)
                .foregroundColor(theme.tertiaryText)

            Spacer()

            Button {
                model.scanForPeers()
            } label: {
                HStack(spacing: 4) {
                    if model.isScanning {
                        ProgressView().controlSize(.small).scaleEffect(0.5)
                            .frame(width: 9, height: 9)
                    } else {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    Text(model.isScanning ? "Searching…" : "Find")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(model.isScanning ? theme.secondaryText : theme.accentText)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(
                    Capsule().fill(theme.accent.opacity(model.isScanning ? 0.06 : 0.14))
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(model.isScanning)
            .help("Search your network for teammates")

            IconButton(symbol: showAddForm ? "minus" : "plus", theme: theme,
                       help: showAddForm ? "Cancel" : "Add a teammate by IP") {
                withAnimation(.easeOut(duration: 0.15)) { showAddForm.toggle() }
            }
        }
    }

    /// Groups and teammates share one scroller. They were separate, each with its
    /// own cap, which meant a few groups pushed the panel taller than the screen.
    /// Together they grow to a sensible maximum and then scroll.
    private var directory: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                groupsSection
                    .padding(.horizontal, 4)
                    .padding(.bottom, 10)

                teamHeader
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)

                VStack(spacing: 2) {
                    ForEach(model.orderedPeers) { peer in
                        peerRow(peer)
                    }
                    if model.peers.isEmpty { emptyTeam }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
        }
        .frame(height: directoryHeight)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var emptyTeam: some View {
        VStack(spacing: 4) {
            Text("No teammates yet")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(theme.secondaryText)
            Text("Use Find to search your network, or + to add an address.")
                .font(.system(size: 10.5))
                .multilineTextAlignment(.center)
                .foregroundColor(theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 20)
    }

    /// Grow with the contents, up to a comfortable maximum before scrolling kicks in.
    private var directoryHeight: CGFloat {
        let groupsBlock: CGFloat = 20 + (model.groups.isEmpty
                                         ? 18
                                         : CGFloat(model.groups.count) * 36) + 10
        let team = 20 + (model.peers.isEmpty ? 76 : CGFloat(model.peers.count) * 36)
        return min(groupsBlock + team + 8, 330)
    }

    private func peerRow(_ peer: Peer) -> some View {
        let selected = model.target == .peer(peer.id)
        let state = model.presence(for: peer)
        let offline = state == .offline
        let hovered = hoveredRow == peer.id
        let muted = model.isMuted(peer)

        return HStack(spacing: 10) {
            Avatar(name: peer.name, theme: theme, size: 28, presence: state)

            Text(peer.name)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundColor(offline || muted ? theme.secondaryText : theme.primaryText)
                .lineLimit(1)

            if muted {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 9))
                    .foregroundColor(theme.tertiaryText)
                    .help("Muted, \(model.muteRemaining(peer)) left")
            }

            Spacer(minLength: 4)

            // Actions appear on hover, or stay put on the row you have selected so
            // the thing you are about to talk to never shifts under the pointer.
            if hovered || selected {
                IconButton(symbol: "hand.wave.fill", theme: theme,
                           help: "Knock: nudge \(peer.name) without talking") {
                    model.knock(peer)
                }
                if peer.removable {
                    Menu {
                        Text(model.address(of: peer))
                        Button("Test connection") { model.testConnection(peer) }
                        Divider()
                        Button("Rename…") { promptRename(peer) }
                        if muted {
                            Button("Unmute (\(model.muteRemaining(peer)) left)") { model.toggleMute(peer) }
                        } else {
                            Button("Mute for 1 hour") { model.toggleMute(peer) }
                        }
                        Divider()
                        Button("Remove \(peer.name)…", role: .destructive) { confirmRemove(peer) }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(theme.secondaryText)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 22, height: 22)
                    .help("More options")
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? theme.selectionFill
                               : (hovered ? theme.surface : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(selected ? theme.selectionStroke : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.target = .peer(peer.id) }
        .onHover { inside in
            hoveredRow = inside ? peer.id : (hoveredRow == peer.id ? nil : hoveredRow)
        }
    }

    // MARK: - Talk deck

    /// The foot of the panel: one key, and a line saying exactly who it reaches.
    private var talkDeck: some View {
        VStack(spacing: 7) {
            talkButton

            VStack(spacing: 1) {
                Text(primaryHint)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(model.isTalking ? theme.liveRed : theme.secondaryText)
                    .lineLimit(1)
                Text("Hold the key or the Space bar")
                    .font(.system(size: 10))
                    .foregroundColor(theme.tertiaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 11)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(
            ZStack {
                theme.elevated
                VStack(spacing: 0) {
                    Rectangle().fill(theme.separator).frame(height: 1)
                    Spacer(minLength: 0)
                }
            }
        )
    }

    /// Always name who the key reaches — the selection above and the key below are
    /// otherwise two unconnected controls. A passing status message ("Knocked Tinu")
    /// takes the line over for a few seconds; the button already says "Talking…", so
    /// that word is not repeated here.
    private var primaryHint: String {
        let status = model.statusText
        if status != "Ready" && status != "Talking…" && status != "Starting…" {
            return status
        }
        return model.isTalking ? "Live · \(target)" : target.prefix(1).uppercased() + target.dropFirst()
    }

    /// "to everyone" / "to Tinu" / "to Design", or a nudge when there is nobody.
    private var target: String {
        guard !model.peers.isEmpty else { return "nobody to reach yet" }
        return "to \(model.targetName)"
    }

    private var talkButton: some View {
        TalkKey(theme: theme, isTalking: model.isTalking, level: model.micLevel)
            .contentShape(Rectangle())
            // A drag with no minimum distance is the reliable press-and-hold on macOS:
            // it begins on mouse-down and ends on mouse-up, however long that takes.
            //
            // This used to be onLongPressGesture(minimumDuration: 0.01, pressing:),
            // which does something quite different — the moment that duration elapses
            // the press is considered *complete*, so `pressing` went false after 10 ms
            // and the microphone closed again straight away. Holding the button with
            // the mouse transmitted a tenth of a second of nothing. The Space bar was
            // unaffected because it never went through this gesture at all, which is
            // why the key worked and the button did not.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !model.isTalking { model.beginTalking() }
                    }
                    .onEnded { _ in model.endTalking() }
            )
    }

    // MARK: - Banners

    private var approvalBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 10, weight: .semibold))
            Text(model.meetingActive ? "Approval mode, in a meeting" : "Approval mode on")
                .font(.system(size: 11, weight: .semibold))
            Spacer()
        }
        .foregroundColor(theme.presence(.busy))
        .padding(.vertical, 6).padding(.horizontal, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.presence(.busy).opacity(0.14))
        )
    }

    private func requestRow(_ request: TalkRequest) -> some View {
        HStack(spacing: 8) {
            Avatar(name: request.name, theme: theme, size: 26, presence: nil)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(request.name) wants to talk")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                Text("Allow to hear their message")
                    .font(.system(size: 10)).foregroundColor(theme.tertiaryText)
            }
            Spacer(minLength: 4)
            Button("Allow") { model.approve(request) }
                .font(.caption).buttonStyle(.borderedProminent).controlSize(.small)
            Button("Decline") { model.decline(request) }
                .font(.caption).buttonStyle(.bordered).controlSize(.small)
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(theme.accent.opacity(0.12))
        )
    }

    // MARK: - Discovery

    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("FOUND ON YOUR NETWORK")
                    .font(.system(size: 9.5, weight: .bold)).kerning(0.8)
                    .foregroundColor(theme.tertiaryText)
                Spacer()
                IconButton(symbol: "xmark", theme: theme, help: "Hide these results") {
                    withAnimation { model.dismissDiscovered() }
                }
            }
            ForEach(model.discoveredPeers) { peer in
                HStack(spacing: 9) {
                    Avatar(name: peer.name, theme: theme, size: 24, presence: nil)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(peer.name)
                            .font(.system(size: 12)).lineLimit(1)
                            .foregroundColor(theme.primaryText)
                        let ip = peer.id.replacingOccurrences(of: "peer:", with: "")
                        if peer.name != ip {
                            Text(ip).font(.system(size: 10)).foregroundColor(theme.tertiaryText)
                        }
                    }
                    Spacer(minLength: 4)
                    Button("Add") { model.addDiscovered(peer) }
                        .font(.caption).controlSize(.small)
                }
                .padding(.vertical, 5).padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.accent.opacity(0.12))
                )
            }
        }
    }

    // MARK: - Add by IP

    private var addByIP: some View {
        VStack(spacing: 6) {
            TextField("Name (optional)", text: $newName)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            HStack(spacing: 6) {
                TextField("Add teammate by IP…", text: $newIP, onCommit: commitIP)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                Button("Add", action: commitIP)
                    .font(.caption)
                    .disabled(newIP.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func commitIP() {
        model.addManualPeer(newIP, name: newName)
        newIP = ""
        newName = ""
        withAnimation { showAddForm = false }   // collapse after adding
    }

    // MARK: - Alerts

    private func confirmRemove(_ peer: Peer) {
        let alert = NSAlert()
        alert.messageText = "Remove \(peer.name)?"
        alert.informativeText = "They'll be taken off your list. You can add them again later."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            model.removePeer(peer)
        }
    }

    private func promptRename(_ peer: Peer) {
        let alert = NSAlert()
        alert.messageText = "Rename teammate"
        alert.informativeText = "Enter a name to identify this teammate."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = peer.name
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            model.rename(peer, to: field.stringValue)
        }
    }
}

// MARK: - Pieces

/// A teammate's initial on a disc tinted from their name, with presence tucked into
/// the corner. Identity at a glance, so seven rows stop looking like seven of the
/// same grey glyph — and it makes the free/busy/offline legend unnecessary.
struct Avatar: View {
    let name: String
    let theme: Theme
    var size: CGFloat = 28
    /// Nil draws no presence dot (used for yourself and for one-off rows).
    var presence: PeerPresence?

    private var offline: Bool { presence == .offline }

    private var initials: String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle().fill(theme.avatarFill(for: name, offline: offline))
                Circle().fill(
                    LinearGradient(colors: [Color.white.opacity(theme.isLight ? 0.35 : 0.16), .clear],
                                   startPoint: .top, endPoint: .bottom)
                )
                Text(initials)
                    .font(.system(size: size * 0.40, weight: .semibold, design: .rounded))
                    .foregroundColor(theme.avatarText(for: name, offline: offline))
            }
            .frame(width: size, height: size)

            if let presence = presence {
                Circle()
                    .fill(theme.presence(presence))
                    .frame(width: size * 0.30, height: size * 0.30)
                    .overlay(Circle().stroke(theme.dotRing, lineWidth: 1.6))
                    .offset(x: 1.5, y: 1.5)
            }
        }
        .frame(width: size, height: size)
    }
}

/// A borderless glyph button that grows a soft disc under the pointer, so the small
/// controls in the header and rows still read as things you can press.
struct IconButton: View {
    let symbol: String
    let theme: Theme
    var help: String = ""
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(hovering ? theme.primaryText : theme.secondaryText)
                .frame(width: 22, height: 22)
                .background(
                    Circle().fill(hovering ? theme.surface : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// The flat-skin push-to-talk key: a soft slab that presses in, glows in the accent
/// colour, turns live red while transmitting and carries a level bar along its foot.
struct TalkKey: View {
    let theme: Theme
    let isTalking: Bool
    var level: Float = 0

    private let corner: CGFloat = 14

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(theme.talkButtonFill(isTalking: isTalking))

            // Light gathers along the top of an unpressed key and drains when held.
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(colors: isTalking
                                   ? [Color.black.opacity(0.18), .clear]
                                   : [Color.white.opacity(0.30), .clear],
                                   startPoint: .top, endPoint: .center)
                )

            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .stroke(Color.black.opacity(isTalking ? 0.30 : 0.14), lineWidth: 1)

            HStack(spacing: 7) {
                MicLevelIcon(level: isTalking ? level : 0,
                             color: theme.talkButtonLabel(isTalking: isTalking),
                             idleOpacity: isTalking ? 0.35 : 1,
                             size: 16)
                Text(isTalking ? "Talking…" : "Hold to Talk")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundColor(theme.talkButtonLabel(isTalking: isTalking))

        }
        .frame(height: 54)
        .scaleEffect(isTalking ? 0.985 : 1)
        .shadow(color: theme.talkGlow(isTalking: isTalking),
                radius: isTalking ? 14 : 9, x: 0, y: isTalking ? 1 : 3)
        .animation(.easeOut(duration: 0.09), value: isTalking)
    }
}

/// A microphone glyph that fills from the bottom with the current input level, the
/// way a hardware meter would. The dim glyph is always visible; a fully-coloured copy
/// is masked to a bottom-anchored bar whose height tracks `level` (0…1).
struct MicLevelIcon: View {
    /// 0…1 input level.
    var level: Float
    /// Colour of the glyph.
    var color: Color
    /// Shown when idle, so the icon still reads as a microphone.
    var idleOpacity: Double = 0.4
    var size: CGFloat = 15

    var body: some View {
        let clamped = CGFloat(min(max(level, 0), 1))
        return Image(systemName: "mic.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundColor(color.opacity(idleOpacity))
            .overlay(
                Image(systemName: "mic.fill")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundColor(color)
                    .mask(
                        GeometryReader { geo in
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                Rectangle()
                                    .frame(height: geo.size.height * clamped)
                            }
                        }
                    )
            )
            .animation(.linear(duration: 0.08), value: clamped)
    }
}
