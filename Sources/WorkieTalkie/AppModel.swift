import Foundation
import Network
import AVFoundation
import Combine
import ServiceManagement
import SwiftUI

/// A teammate we can talk to — found via Bonjour, broadcast, added by IP, or auto-learned.
struct Peer: Identifiable, Equatable {
    let id: String          // stable id
    let name: String        // friendly display name
    let endpoint: NWEndpoint
    var removable: Bool = false   // manual/auto peers can be removed from the list
    static func == (l: Peer, r: Peer) -> Bool { l.id == r.id && l.name == r.name }
}

/// Who the talk key reaches.
enum TalkTarget: Equatable {
    case everyone
    case peer(String)     // Peer.id
    case group(String)    // PeerGroup.id
}

/// Which screen the panel is showing. Settings and the group editor are screens in
/// the same popover rather than windows.
enum PanelScreen: Equatable {
    case team
    case settings
    /// Editing an existing group by id, or nil to create a new one.
    case groupEditor(String?)
}

/// How a teammate is doing right now, from their heartbeats.
enum PeerPresence {
    case available   // on the network, happy to be talked to
    case busy        // on the network, but in approval mode or a meeting
    case offline     // not heard from recently
}

/// A pending "wants to talk" request while approval mode is active.
struct TalkRequest: Identifiable, Equatable {
    let id: String          // peer IP key
    let name: String
}

/// Central coordinator wiring together discovery, capture, playback, push-to-talk,
/// approval mode, in-app prompts and calendar.
final class AppModel: ObservableObject {
    @Published var peers: [Peer] = []
    /// Who the talk key reaches. Was a nullable peer id; a group is a third kind of
    /// target, and two nullable fields would have let "a peer AND a group" happen.
    @Published var target: TalkTarget = .everyone

    /// Groups you made, plus groups you were put in by someone else.
    @Published var groups: [PeerGroup] = []

    /// Groups you have left, against the membership they had when you left.
    ///
    /// Leaving used to be local only, so the owner never found out and their next
    /// re-announcement — one goes out about every minute — simply put the group back.
    /// The leave is now sent to the owner, and this is the belt to that braces: a UDP
    /// message can be lost, and until the owner acts on one we must not let their
    /// republishes undo the decision. Keyed by the membership at the time so that the
    /// owner deliberately adding you back later still works.
    private var leftGroups: [String: String] = [:]

    /// Which panel screen is showing.
    @Published var screen: PanelScreen = .team
    @Published var isTalking = false
    /// Live microphone level while transmitting (0…1), and how many voice packets
    /// this transmission has actually put on the wire. Together they answer "is this
    /// thing really sending?" without needing to hear the beep.
    @Published var micLevel: Float = 0
    @Published var sentPackets = 0
    @Published var sentTargets = 0
    @Published var isReceiving = false
    /// Level of the voice currently coming in (0…1), for the "is talking" popup.
    @Published var receiveLevel: Float = 0
    @Published var statusText = "Starting…"

    // Settings
    @Published var chirpVolume: Double = (UserDefaults.standard.object(forKey: "chirpVolume") as? Double) ?? 1.0
    @Published var requireApproval: Bool = UserDefaults.standard.bool(forKey: "requireApproval")
    @Published var calendarEnabled: Bool = UserDefaults.standard.bool(forKey: "calendarEnabled")
    @Published var launchAtLogin: Bool = true
    @Published var theme: Theme = AppModel.storedTheme()
    @Published var startTone: Tone = Tone.start(from: UserDefaults.standard.string(forKey: "startTone"))

    /// Palettes have been renamed and reshuffled since the first builds, so an old
    /// stored value is mapped forward rather than silently falling back to System.
    private static func storedTheme() -> Theme {
        let raw = UserDefaults.standard.string(forKey: "theme") ?? ""
        if let theme = Theme(rawValue: raw) { return theme }
        switch raw {
        case "green": return .graphite      // the old phosphor-green field radio
        default:      return .system
        }
    }

    // Approval-mode runtime state
    /// True while the screen is locked, the screensaver is up or the display has gone
    /// to sleep. Nothing is played and no heartbeat is sent while it holds.
    @Published var isAway = false

    @Published var meetingActive = false             // driven by calendar
    @Published var calendarAuthorized = false
    @Published var pendingRequests: [TalkRequest] = []

    /// Teammates found on the network but not yet added to your list.
    @Published var discoveredPeers: [Peer] = []
    @Published var isScanning = false

    /// Set by AppDelegate — makes sure the panel is on screen, since Settings now
    /// lives inside it and the right-click menu can ask for it while it is closed.
    var revealPanel: (() -> Void)?
    /// Set by AppDelegate — opens the About window.
    var openAbout: (() -> Void)?
    /// Set by AppDelegate — re-matches the popover's light/dark appearance to the
    /// palette. Native controls (sliders, switches, menus, text fields) take their
    /// colours from the window, not from us, so switching palette with the panel
    /// already open used to leave them dressed for the previous one.
    var refreshAppearance: (() -> Void)?

    /// Your display name — how teammates see you. Editable and persisted.
    @Published var myName: String = {
        if let saved = UserDefaults.standard.string(forKey: "myName"), !saved.isEmpty {
            return saved
        }
        return Host.current().localizedName ?? "Mac"
    }()

    private let net = Networker()
    private let broadcast = BroadcastDiscovery()
    private let sender = AudioSender()
    private let receiver = AudioReceiver()
    private let calendar = CalendarMonitor()
    private let away = AwayMonitor()
    private let scanner = SubnetScanner()
    private var serviceName = ""
    private var statusResetWork: DispatchWorkItem?

    // Presence: last heartbeat time + busy flag per peer IP.
    private var lastSeen: [String: Date] = [:]
    private var peerBusy: [String: Bool] = [:]
    private var heartbeatTimer: Timer?
    /// Bumped on each heartbeat tick so the list re-renders (e.g. peers going grey).
    @Published private var presenceTick = 0

    /// Set by AppDelegate — shows an in-app popup near the menu bar icon.
    var showToast: ((String, String) -> Void)?
    /// Set by AppDelegate — shows the interactive "wants to talk" prompt.
    var showRequestPopup: ((String, @escaping () -> Void, @escaping () -> Void) -> Void)?
    /// Set by AppDelegate — hides that prompt.
    var hideRequestPopup: (() -> Void)?
    /// Set by AppDelegate — hides the menu-bar popup.
    var hideToast: (() -> Void)?

    // Peer sources, merged into `peers`.
    private var known: [String: Peer] = [:]         // manual + broadcast + auto, keyed by IP
    private var userNamed: Set<String> = []         // IPs the user renamed (don't overwrite)
    /// IPs that may reach us, each with the time their approval lapses. Approval is
    /// granted once per person and refreshed whenever they talk (see approvalWindow).
    private var approvedUntil: [String: Date] = [:]
    /// Approval expires after this much quiet, so a morning "yes" doesn't last all day.
    private let approvalWindow: TimeInterval = 10 * 60
    /// Voice captured while a request is waiting, replayed the moment you allow it.
    private var heldAudio: [String: [Data]] = [:]
    /// ~15 s of 16 kHz mono audio — plenty for a walkie-talkie message.
    private let heldAudioLimit = 480_000

    /// Our own addresses — never list ourselves as a teammate. Recomputed whenever
    /// the Mac changes network, since a Wi-Fi switch hands us a brand new IP.
    private var myAddresses: Set<String> = localIPv4Addresses()

    /// Has this transmission already sounded our own start beep?
    private var sideTonePlayed = false

    private var lastAutoScan = Date.distantPast

    /// Reachability tests in flight, keyed by IP, with the time they were started.
    private var pendingTests: [String: Date] = [:]

    /// Peers silenced until a given time — nothing from them plays or prompts.
    private var mutedUntil: [String: Date] = [:]
    private let muteDuration: TimeInterval = 60 * 60

    // What incoming voice is allowed to do. Audio arrives on the network queue and
    // must not wait on the main thread (UI work there was causing dropouts), so the
    // decision is taken from this small lock-guarded snapshot instead of the live
    // dictionaries above.
    private enum AudioGate { case play, hold, drop }
    private let gateLock = NSLock()
    private var gateApprovalActive = false
    private var gateApproved: Set<String> = []
    private var gateMuted: Set<String> = []
    private var gateAway = false

    private func gate(for ip: String) -> AudioGate {
        gateLock.lock(); defer { gateLock.unlock() }
        // Nobody is at the Mac: a locked screen, a screensaver or a sleeping display.
        // Dropped rather than held — holding would empty a backlog of old conversation
        // into the room the moment the screen came back.
        if gateAway { return .drop }
        if gateMuted.contains(ip) { return .drop }
        if !gateApprovalActive { return .play }
        return gateApproved.contains(ip) ? .play : .hold
    }

    /// Re-publish the snapshot. Call on the main thread after any change to approval
    /// or mute state; also refreshed on the heartbeat so lapses take effect.
    private func refreshGate() {
        let now = Date()
        let approved = Set(approvedUntil.filter { $0.value > now }.keys)
        let muted = Set(mutedUntil.filter { $0.value > now }.keys)
        let active = approvalActive
        let away = isAway
        gateLock.lock()
        gateApproved = approved
        gateMuted = muted
        gateApprovalActive = active
        gateAway = away
        gateLock.unlock()
    }

    private let knownKey = "knownPeers"
    private let namedKey = "userNamedPeers"

    /// Approval is enforced when the user turned it on OR a meeting is in progress.
    var approvalActive: Bool { requireApproval || meetingActive }

    func start() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }

        serviceName = "\(myName)#\(String(UUID().uuidString.prefix(4)))"
        loadKnownPeers()
        loadGroups()

        net.onPeersChanged = { [weak self] peers in
            DispatchQueue.main.async {
                // Bonjour hits are candidates, not automatic team members.
                for p in peers { self?.noteCandidate(ip: self?.ip(of: p.endpoint) ?? "", name: p.name) }
            }
        }
        net.onAudio = { [weak self] data, endpoint in
            guard let self = self else { return }
            let ip = self.ip(of: endpoint)
            switch self.gate(for: ip) {
            case .play:
                self.receiver.play(data)                 // stays off the main thread
            case .hold:
                DispatchQueue.main.async { self.holdAudio(ip: ip, data: data) }
            case .drop:
                break                                    // muted
            }
        }
        net.onControl = { [weak self] type, name, endpoint in
            guard let self = self else { return }
            DispatchQueue.main.async { self.handleControl(type, name: name, endpoint: endpoint) }
        }

        sender.onLevel = { [weak self] level in self?.micLevel = level }
        receiver.onLevel = { [weak self] level in self?.receiveLevel = level }
        sender.onReady = { [weak self] in
            self?.playSideToneIfNeeded()
            self?.ensureInputVolume()
        }
        sender.onFailure = { [weak self] in
            self?.flashStatus("⚠︎ Microphone unavailable. Check mic access", seconds: 6)
        }

        receiver.start()
        receiver.setStartTone(startTone)
        receiver.setChirpVolume(Float(chirpVolume))
        net.start(serviceName: serviceName)

        net.onNetworkChange = { [weak self] in self?.handleNetworkChange() }

        broadcast.onPeer = { [weak self] ip, name in
            self?.noteCandidate(ip: ip, name: name)
        }
        broadcast.start(token: serviceName, name: myName)

        away.onChange = { [weak self] in self?.handleAwayChange($0) }
        away.start()
        isAway = away.isAway
        refreshGate()

        scanner.onFinished = { [weak self] in
            guard let self = self else { return }
            self.isScanning = false
            if self.discoveredPeers.isEmpty && self.peers.isEmpty {
                self.flashStatus("No teammates found. Try adding by IP", seconds: 4)
            }
        }

        calendar.onAuthorizationChanged = { [weak self] ok in self?.calendarAuthorized = ok }
        calendar.onMeetingStateChanged = { [weak self] active in self?.setMeetingActive(active) }
        if calendarEnabled { calendar.resumeIfAuthorized() }

        setupLaunchAtLogin()
        refreshGate()
        startHeartbeat()

        statusText = "Ready"
    }

    // MARK: - Presence

    /// Tell known teammates we're alive (and whether we're accepting talk) every few
    /// seconds. Anyone we haven't heard from in a while shows as offline.
    private func startHeartbeat() {
        sendHeartbeat()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.sendHeartbeat()
            self?.refreshGate()         // pick up approval/mute expiry
            self?.rescanIfSomeoneIsMissing()
            self?.presenceTick &+= 1    // refresh the list so peers can go grey
        }
    }

    private func sendHeartbeat() {
        // Silence is the honest signal. Teammates fade us to grey after ~16 s of it,
        // which is exactly right: a locked Mac cannot be reached, and saying so saves
        // somebody talking into a room with nobody in it.
        guard !isAway else { return }
        let type = approvalActive ? Networker.presenceBusy : Networker.presenceFree
        let targets = known.values.map { $0.endpoint }
        guard !targets.isEmpty else { return }
        net.send(controlPayload(type), to: targets)

        // Re-announce our groups every minute or so. A member who was asleep when the
        // group was made, or who reinstalled and lost it, picks it back up on their
        // own — nobody has to remember to re-share anything.
        heartbeatCount &+= 1
        if heartbeatCount % 12 == 0 { republishGroups() }
    }

    private var heartbeatCount = 0

    /// If a teammate has been unreachable for a while their saved address is probably
    /// stale, so sweep the network occasionally to find them again. Throttled, and only
    /// when somebody is actually missing.
    private func rescanIfSomeoneIsMissing() {
        guard !isScanning, !peers.isEmpty else { return }
        guard Date().timeIntervalSince(lastAutoScan) > 120 else { return }
        let missing = peers.contains { presence(for: $0) == .offline }
        guard missing else { return }
        lastAutoScan = Date()
        var payload = Data([Networker.probe])
        payload.append(myName.data(using: .utf8) ?? Data())
        scanner.scan(payload: payload, port: Networker.audioPort.rawValue)
    }

    /// Current presence for a teammate: green / yellow / grey.
    func presence(for peer: Peer) -> PeerPresence {
        let ip = ipKey(from: peer.id)
        guard let seen = lastSeen[ip], Date().timeIntervalSince(seen) < 16 else { return .offline }
        return (peerBusy[ip] ?? false) ? .busy : .available
    }

    // MARK: - Onboarding

    var needsOnboarding: Bool { !UserDefaults.standard.bool(forKey: "didOnboard") }

    func completeOnboarding(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { updateMyName(trimmed) }
        UserDefaults.standard.set(true, forKey: "didOnboard")
    }

    // MARK: - Launch at login

    private func setupLaunchAtLogin() {
        if UserDefaults.standard.object(forKey: "launchAtLogin") == nil {
            setLaunchAtLogin(true)          // default ON for first launch
        } else {
            launchAtLogin = UserDefaults.standard.bool(forKey: "launchAtLogin")
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        launchAtLogin = on
        UserDefaults.standard.set(on, forKey: "launchAtLogin")
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Workie Talkie launch-at-login error: \(error)")
        }
    }

    // MARK: - Knock

    /// Send a knock nudge to a specific teammate (no audio).
    func knock(_ peer: Peer) {
        net.send(controlPayload(Networker.knock), to: [peer.endpoint])
        flashStatus("👋 Knocked \(peer.name)")
    }

    /// Knock everyone on the team at once.
    func knockEveryone() {
        guard !peers.isEmpty else { flashStatus("No teammates to knock"); return }
        net.send(controlPayload(Networker.knock), to: peers.map { $0.endpoint })
        flashStatus("👋 Knocked everyone (\(peers.count))")
    }

    /// The team list as it is shown: reachable people first, then anyone in approval
    /// mode, then whoever is offline — alphabetical within each band. Sorting here
    /// rather than in `peers` keeps the wire order alone; this is a display concern,
    /// and it re-evaluates on each presence tick so somebody coming online moves up.
    var orderedPeers: [Peer] {
        _ = presenceTick    // re-read when presence changes
        func rank(_ peer: Peer) -> Int {
            switch presence(for: peer) {
            case .available: return 0
            case .busy:      return 1
            case .offline:   return 2
            }
        }
        return peers.sorted {
            let (a, b) = (rank($0), rank($1))
            if a != b { return a < b }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// How many teammates are reachable right now (green or yellow).
    var onlineCount: Int {
        peers.filter { presence(for: $0) != .offline }.count
    }

    /// Show a status message briefly, then fall back to the resting state.
    private func flashStatus(_ message: String, seconds: TimeInterval = 3) {
        statusText = message
        statusResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.statusText == message {   // only reset if it hasn't changed
                self.statusText = self.isTalking ? "Talking…" : "Ready"
            }
        }
        statusResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: - Incoming control handling

    private func handleControl(_ type: UInt8, name: String?, endpoint: NWEndpoint) {
        let ip = self.ip(of: endpoint)

        // Any packet proves they're reachable right now.
        lastSeen[ip] = Date()

        // Group packets carry a record in the trailing bytes, not a display name, so
        // they are handled before anything treats that string as somebody's name.
        if type == Networker.groupSync || type == Networker.groupDrop {
            handleGroupPacket(type, raw: name, from: ip)
            return
        }

        // Any packet carrying a name is a chance to notice that a teammate has moved to
        // a new address. Doing this for every message — not just heartbeats — is what
        // stops one stale entry making somebody permanently unreachable.
        if known[ip] == nil { healAddress(ip: ip, name: name) }

        // A muted teammate stays visible (presence still updates) but can't make a
        // sound, raise a prompt or knock.
        if isMutedIP(ip),
           type == Networker.talkStart || type == Networker.talkEnd || type == Networker.knock {
            return
        }

        switch type {
        case Networker.presenceFree, Networker.presenceBusy:
            peerBusy[ip] = (type == Networker.presenceBusy)
            if known[ip] != nil {
                learnPeer(ip: ip, name: name)        // keep their name fresh
            } else {
                healAddress(ip: ip, name: name)      // same person on a new address?
                noteCandidate(ip: ip, name: name)    // they added us — offer them back
            }
            presenceTick &+= 1

        case Networker.talkStart:
            learnPeer(ip: ip, name: name)
            // While away we do not even answer: no beep, no voice, and no "wants to
            // talk" prompt queued up to ambush whoever unlocks the Mac.
            guard !isAway else { return }
            if approvalActive && !isApproved(ip) {
                // Hold the caller, raise a request, don't play anything yet.
                sendControl(Networker.hold, toIP: ip)
                raiseRequest(ip: ip, name: name ?? peerName(ip))
            } else {
                if approvalActive {
                    approvedUntil[ip] = Date().addingTimeInterval(approvalWindow)
                    refreshGate()
                }
                yieldMicrophoneForIncoming()
                receiver.control(Networker.talkStart)
                isReceiving = true
                // Say who it is, the same way a knock announces itself, so you know
                // who's speaking without opening the panel.
                showToast?(name ?? peerName(ip), "talking")
            }

        case Networker.talkEnd:
            if approvalActive && !isApproved(ip) { return }
            guard !isAway else { return }
            receiver.control(Networker.talkEnd)
            isReceiving = false
            receiveLevel = 0
            hideToast?()

        // Sender-side responses from a peer we tried to reach:
        case Networker.hold:
            flashStatus("Waiting for \(name ?? "them") to accept…", seconds: 5)
        case Networker.accept:
            flashStatus("\(name ?? "They") accepted. Go ahead")
        case Networker.decline:
            flashStatus("\(name ?? "They") are busy")

        case Networker.probe:
            // Someone is looking for teammates — answer so they can find us.
            sendControl(Networker.probeReply, toIP: ip)
            noteCandidate(ip: ip, name: name)

        case Networker.probeReply:
            noteTestReply(ip: ip)
            healAddress(ip: ip, name: name)
            noteCandidate(ip: ip, name: name)

        case Networker.knock:
            learnPeer(ip: ip, name: name)
            guard !isAway else { return }      // nobody here to nudge
            let who = name ?? peerName(ip)
            receiver.playKnock()
            showToast?(who, "knock")
            flashStatus("👋 \(who) knocked")

        default:
            break
        }
    }

    // MARK: - Talking

    func beginTalking() {
        guard !isTalking else { return }
        let targets = currentTargets()
        guard !targets.isEmpty else { flashStatus("No teammates found"); return }
        isTalking = true
        sentPackets = 0
        sentTargets = targets.count
        statusText = "Talking…"
        sideTonePlayed = false
        // Tell the other side straight away — their beep plays on their own audio
        // route and is unaffected by what our microphone is doing.
        net.send(controlPayload(Networker.talkStart), to: targets)
        sender.start { [weak self] data in
            guard let self = self else { return }
            let destinations = self.currentTargets()
            self.net.send(data, to: destinations)
            DispatchQueue.main.async {
                self.sentPackets += 1
                self.sentTargets = destinations.count
            }
        }

        // Safety net in case the ready callback never arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.playSideToneIfNeeded()
        }
    }

    // MARK: - System microphone level

    /// Put the Mac's microphone level back up if it has been left low — typically by a
    /// meeting app that lowers it and never restores it. Checked when the panel is
    /// opened and again when the microphone starts, so it covers a device change too.
    ///
    /// Devices with no adjustable level (many USB interfaces) simply report nothing and
    /// are left alone; the auto gain in `AudioSender` covers those.
    func ensureInputVolume() {
        guard let level = SystemAudio.inputVolume(), level < SystemAudio.lowThreshold else { return }
        if SystemAudio.setInputVolume(SystemAudio.comfortableLevel) {
            NSLog("Workie Talkie: raised input level from %.2f to %.2f",
                  level, SystemAudio.comfortableLevel)
        }
    }

    /// Someone is talking to us and we are not talking ourselves, so there is no reason
    /// to keep holding the microphone through its grace period. Handing it back now
    /// returns a Bluetooth headset to full quality for their voice.
    ///
    /// Releasing it costs a route switch of its own, so playback is held for a moment —
    /// buffered, not dropped — and their beep and first words survive it.
    private func yieldMicrophoneForIncoming() {
        guard !isTalking, sender.isWarm else { return }
        receiver.settle(for: 0.45)
        sender.releaseNow()
    }

    /// Our own start beep, played once the microphone is actually running so the
    /// Bluetooth route switch can't swallow it.
    private func playSideToneIfNeeded() {
        guard isTalking, !sideTonePlayed else { return }
        sideTonePlayed = true
        receiver.control(Networker.talkStart)
    }

    /// Wipe every stored setting and teammate. Deleting the app does not do this —
    /// macOS keeps preferences outside the bundle — so a reinstall would otherwise come
    /// back with all the old (possibly stale) addresses.
    func resetAllData() {
        let defaults = UserDefaults.standard
        for key in ["knownPeers", "userNamedPeers", "myName", "chirpVolume", "theme", "skin",
                    "startTone", "endTone", "groups", "leftGroups",
                    "requireApproval", "calendarEnabled", "launchAtLogin", "didOnboard"] {
            defaults.removeObject(forKey: key)
        }
        defaults.synchronize()

        known.removeAll()
        userNamed.removeAll()
        discoveredPeers.removeAll()
        lastSeen.removeAll()
        peerBusy.removeAll()
        approvedUntil.removeAll()
        mutedUntil.removeAll()
        heldAudio.removeAll()
        pendingTests.removeAll()
        target = .everyone
        groups.removeAll()
        leftGroups.removeAll()
        rebuildPeers()
        refreshGate()
        flashStatus("Everything reset. Quit and reopen the app", seconds: 10)
    }

    /// Called when the app is quitting — hand the microphone back at once rather than
    /// waiting out the grace period.
    func shutdown() {
        sender.releaseNow()
    }

    func endTalking() {
        guard isTalking else { return }
        isTalking = false
        micLevel = 0
        statusText = "Ready"
        // Sound the end tick BEFORE handing the microphone back. While the mic is still
        // open the audio route is settled, so the tick always makes it out; releasing
        // first would let the profile switch swallow it.
        receiver.control(Networker.talkEnd)
        sender.stop()
        net.send(controlPayload(Networker.talkEnd), to: currentTargets())
    }

    private func controlPayload(_ type: UInt8) -> Data {
        var data = Data([type])
        data.append(myName.data(using: .utf8) ?? Data())
        return data
    }

    private func sendControl(_ type: UInt8, toIP ip: String) {
        net.send(controlPayload(type), to: [endpoint(forHostString: ip)])
    }

    private func currentTargets() -> [NWEndpoint] {
        switch target {
        case .everyone:
            return peers.map { $0.endpoint }
        case .peer(let id):
            guard let p = peers.first(where: { $0.id == id }) else { return [] }
            return [p.endpoint]
        case .group(let id):
            guard let group = groups.first(where: { $0.id == id }) else { return [] }
            // Send by address rather than via `peers`: a group you were added to can
            // contain someone who is not on your own list, and they should still hear
            // you. Our own address is skipped so we never talk to ourselves.
            return group.memberIPs
                .filter { !isSelf($0) }
                .map { endpoint(forHostString: $0) }
        }
    }

    /// What the talk key is pointed at, in words.
    var targetName: String {
        switch target {
        case .everyone:     return "everyone"
        case .peer(let id): return peers.first(where: { $0.id == id })?.name ?? "everyone"
        case .group(let id): return groups.first(where: { $0.id == id })?.name ?? "everyone"
        }
    }

    // MARK: - Away

    /// The screen locked, or came back. Everything that makes noise is already gated
    /// on `isAway`; this deals with what was in flight when it changed.
    private func handleAwayChange(_ away: Bool) {
        isAway = away
        refreshGate()
        if away {
            // Anything mid-flight stops now rather than finishing into an empty room.
            if isTalking { endTalking() }
            isReceiving = false
            hideToast?()
            hideRequestPopup?()
            pendingRequests.removeAll()
            heldAudio.removeAll()
            sender.releaseNow()
        } else {
            // Say hello straight away rather than making teammates wait out a
            // heartbeat interval before we go green again.
            sendHeartbeat()
            presenceTick &+= 1
        }
    }

    // MARK: - Groups

    /// Groups sorted for display: yours first, then ones you were added to.
    var orderedGroups: [PeerGroup] {
        groups.sorted {
            if $0.isMine != $1.isMine { return $0.isMine }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// How many people in a group can be reached right now.
    func onlineCount(in group: PeerGroup) -> Int {
        group.memberIPs.filter { ip in
            guard !isSelf(ip), let seen = lastSeen[ip] else { return false }
            return Date().timeIntervalSince(seen) < 16
        }.count
    }

    /// Members that can actually be reached — excludes ourselves.
    func memberCount(of group: PeerGroup) -> Int {
        group.memberIPs.filter { !isSelf($0) }.count
    }

    /// Create a group, or rename/re-scope an existing one, then tell its members.
    /// Anyone dropped from the membership is told too, otherwise the group would
    /// linger on their machine for ever.
    func saveGroup(id: String?, name: String, memberIPs: [String]) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !memberIPs.isEmpty else { return }

        var dropped: [String] = []
        var group: PeerGroup
        if let id = id, let index = groups.firstIndex(where: { $0.id == id }) {
            guard groups[index].isMine else { return }   // not ours to change
            dropped = groups[index].memberIPs.filter { !memberIPs.contains($0) }
            group = groups[index]
            group.name = trimmed
            group.memberIPs = memberIPs
            groups[index] = group
        } else {
            group = PeerGroup(name: trimmed, memberIPs: memberIPs, ownerName: myName)
            groups.append(group)
        }
        saveGroups()
        push(group)
        for ip in dropped { sendGroupDrop(group, toIP: ip) }
        flashStatus("Saved “\(trimmed)”")
    }

    /// Delete a group you own (telling its members), or leave one you were added to.
    func deleteGroup(_ group: PeerGroup) {
        if group.isMine {
            for ip in group.memberIPs where !isSelf(ip) { sendGroupDrop(group, toIP: ip) }
        } else if let owner = group.ownerIP {
            // Tell the owner, so they take us out of the group rather than carrying on
            // announcing it to us for ever.
            leftGroups[group.id] = group.membershipSignature
            sendGroupDrop(group, toIP: owner)
        }
        groups.removeAll { $0.id == group.id }
        if target == .group(group.id) { target = .everyone }
        saveGroups()
        flashStatus(group.isMine ? "Deleted “\(group.name)”" : "Left “\(group.name)”")
    }

    func knockGroup(_ group: PeerGroup) {
        let targets = group.memberIPs.filter { !isSelf($0) }.map { endpoint(forHostString: $0) }
        guard !targets.isEmpty else { flashStatus("Nobody in that group"); return }
        net.send(controlPayload(Networker.knock), to: targets)
        flashStatus("👋 Knocked \(group.name)")
    }

    /// Send a group definition to everyone in it.
    private func push(_ group: PeerGroup) {
        guard group.isMine else { return }
        let text = group.payload(senderName: myName)
        var data = Data([Networker.groupSync])
        data.append(text.data(using: .utf8) ?? Data())
        let targets = group.memberIPs.filter { !isSelf($0) }.map { endpoint(forHostString: $0) }
        guard !targets.isEmpty else { return }
        net.send(data, to: targets)
    }

    private func sendGroupDrop(_ group: PeerGroup, toIP ip: String) {
        guard !isSelf(ip) else { return }
        var data = Data([Networker.groupDrop])
        data.append(group.dropPayload(senderName: myName).data(using: .utf8) ?? Data())
        net.send(data, to: [endpoint(forHostString: ip)])
    }

    /// Re-announce our groups so somebody who was offline when they were made — or
    /// who reinstalled — picks them up without the owner having to do anything.
    private func republishGroups() {
        for group in groups where group.isMine { push(group) }
    }

    /// A group definition arriving from someone else. We only ever accept a record
    /// that the sender owns, and only about ourselves: a machine can add us to its
    /// group, but it cannot hand us a group belonging to a third party.
    private func handleGroupPacket(_ type: UInt8, raw: String?, from ip: String) {
        guard let raw = raw, !isMutedIP(ip) else { return }

        if type == Networker.groupDrop {
            guard let id = PeerGroup.parseID(raw) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard let index = self.groups.firstIndex(where: { $0.id == id }) else { return }
                if self.groups[index].isMine {
                    // A member asking to be taken out. Removing them here is what makes
                    // leaving stick: otherwise our own republish puts it back on them.
                    guard self.groups[index].memberIPs.contains(ip) else { return }
                    self.groups[index].memberIPs.removeAll { $0 == ip }
                    let group = self.groups[index]
                    if group.memberIPs.filter({ !self.isSelf($0) }).isEmpty {
                        self.groups.remove(at: index)   // nobody left in it
                        if self.target == .group(id) { self.target = .everyone }
                    } else {
                        self.push(group)                // tell the rest
                    }
                    self.saveGroups()
                    self.flashStatus("\(self.peerName(ip)) left “\(group.name)”")
                } else if self.groups[index].ownerIP == ip {
                    // The owner withdrawing it, or taking us out.
                    self.groups.remove(at: index)
                    if self.target == .group(id) { self.target = .everyone }
                    self.saveGroups()
                }
            }
            return
        }

        guard let incoming = PeerGroup.parse(raw, from: ip) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // Ignore a group we are not actually in — nobody gets to fill our panel
            // with groups we have nothing to do with.
            guard incoming.memberIPs.contains(where: { self.isSelf($0) }) else { return }

            // A group we walked away from. If the membership is exactly what it was
            // when we left, this is a stale republish and our leave never landed —
            // ignore it and say so again. A *different* membership means the owner has
            // since edited the group, so being in it is a fresh decision we honour.
            if let signature = self.leftGroups[incoming.id] {
                if signature == incoming.membershipSignature {
                    self.sendGroupDrop(incoming, toIP: ip)
                    return
                }
                self.leftGroups.removeValue(forKey: incoming.id)
                self.saveGroups()
            }

            if let index = self.groups.firstIndex(where: { $0.id == incoming.id }) {
                guard self.groups[index].ownerIP == ip else { return }   // not theirs to change
                self.groups[index] = incoming
            } else {
                self.groups.append(incoming)
                self.flashStatus("Added to “\(incoming.name)” by \(incoming.ownerName)")
            }
            self.learnPeer(ip: ip, name: incoming.ownerName)
            self.saveGroups()
        }
    }

    /// Follow a teammate to a new address inside every group they belong to.
    /// Groups are keyed by address like everything else, so without this a member
    /// whose IP changed would quietly stop hearing the group they are still in.
    private func migrateGroupMembership(from old: String, to new: String) {
        var changed = false
        for index in groups.indices where groups[index].memberIPs.contains(old) {
            groups[index].memberIPs = groups[index].memberIPs.map { $0 == old ? new : $0 }
            changed = true
            if groups[index].isMine { push(groups[index]) }   // tell the others too
        }
        if changed { saveGroups() }
    }

    private func saveGroups() {
        UserDefaults.standard.set(groups.map { $0.stored }, forKey: "groups")
        UserDefaults.standard.set(leftGroups, forKey: "leftGroups")
    }

    private func loadGroups() {
        if let left = UserDefaults.standard.dictionary(forKey: "leftGroups") as? [String: String] {
            leftGroups = left
        }
        guard let raw = UserDefaults.standard.array(forKey: "groups") as? [[String: String]] else { return }
        groups = raw.compactMap { PeerGroup(stored: $0) }
    }

    // MARK: - Approval mode

    // MARK: - Mute

    /// Is this teammate currently silenced?
    func isMuted(_ peer: Peer) -> Bool { isMutedIP(ipKey(from: peer.id)) }

    private func isMutedIP(_ ip: String) -> Bool {
        guard let until = mutedUntil[ip] else { return false }
        if until > Date() { return true }
        mutedUntil.removeValue(forKey: ip)   // expired
        return false
    }

    /// How long is left on a mute, as friendly text (e.g. "43 min").
    func muteRemaining(_ peer: Peer) -> String {
        guard let until = mutedUntil[ipKey(from: peer.id)] else { return "" }
        let mins = max(1, Int(until.timeIntervalSinceNow / 60).advanced(by: 0))
        return mins >= 60 ? "1 hr" : "\(mins) min"
    }

    /// Silence a teammate for an hour, or lift it if they're already muted.
    func toggleMute(_ peer: Peer) {
        let ip = ipKey(from: peer.id)
        if isMutedIP(ip) {
            mutedUntil.removeValue(forKey: ip)
            flashStatus("🔊 Unmuted \(peer.name)")
        } else {
            mutedUntil[ip] = Date().addingTimeInterval(muteDuration)
            pendingRequests.removeAll { $0.id == ip }   // drop anything they had waiting
            heldAudio.removeValue(forKey: ip)
            hideRequestPopup?()
            flashStatus("🔇 Muted \(peer.name) for 1 hour")
        }
        refreshGate()
        presenceTick &+= 1   // refresh the row
    }

    /// Is this peer currently cleared to reach us (and not lapsed)?
    private func isApproved(_ ip: String) -> Bool {
        guard let until = approvedUntil[ip] else { return false }
        if until > Date() { return true }
        approvedUntil.removeValue(forKey: ip)   // lapsed — they'll be asked again
        return false
    }

    /// Stash voice that arrives while a request is pending, up to a sane cap.
    private func holdAudio(ip: String, data: Data) {
        guard pendingRequests.contains(where: { $0.id == ip }) else { return }
        var chunks = heldAudio[ip] ?? []
        let size = chunks.reduce(0) { $0 + $1.count }
        guard size < heldAudioLimit else { return }   // stop growing, keep the start
        chunks.append(data)
        heldAudio[ip] = chunks
    }

    /// Play back everything we held for this peer, then let their live audio through.
    private func replayHeldAudio(ip: String) {
        guard let chunks = heldAudio.removeValue(forKey: ip), !chunks.isEmpty else { return }
        receiver.control(Networker.talkStart)      // chirp, like a fresh transmission
        for chunk in chunks { receiver.play(chunk) }
        receiver.control(Networker.talkEnd)
    }

    private func raiseRequest(ip: String, name: String) {
        if !pendingRequests.contains(where: { $0.id == ip }) {
            pendingRequests.append(TalkRequest(id: ip, name: name))
            receiver.playKnock()      // audible cue that someone's asking
            showRequestPopup?(name,
                              { [weak self] in self?.approve(ip: ip) },
                              { [weak self] in self?.decline(ip: ip) })
        }
    }

    func approve(ip: String) {
        approvedUntil[ip] = Date().addingTimeInterval(approvalWindow)
        pendingRequests.removeAll { $0.id == ip }
        hideRequestPopup?()
        sendControl(Networker.accept, toIP: ip)
        refreshGate()
        replayHeldAudio(ip: ip)          // play what they said while waiting
        flashStatus("\(peerName(ip)) can now reach you")
    }

    func decline(ip: String) {
        pendingRequests.removeAll { $0.id == ip }
        heldAudio.removeValue(forKey: ip)   // discard what we were holding
        refreshGate()
        hideRequestPopup?()
        sendControl(Networker.decline, toIP: ip)
    }

    func approve(_ request: TalkRequest) { approve(ip: request.id) }
    func decline(_ request: TalkRequest) { decline(ip: request.id) }

    // MARK: - Settings actions

    /// Rename yourself; teammates pick up the new name within a couple of seconds.
    func updateMyName(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        myName = name
        UserDefaults.standard.set(name, forKey: "myName")
        broadcast.updateName(name)
    }

    /// Move to a panel screen. Leaving the team screen also makes sure the panel is
    /// up, because the right-click menu can ask for Settings with nothing on screen.
    func show(_ screen: PanelScreen) {
        if screen != .team { revealPanel?() }
        withAnimation(.easeInOut(duration: 0.22)) { self.screen = screen }
    }

    func setTheme(_ theme: Theme) {
        self.theme = theme
        UserDefaults.standard.set(theme.rawValue, forKey: "theme")
        refreshAppearance?()
    }


    func updateChirpVolume(_ volume: Double) {
        chirpVolume = volume
        receiver.setChirpVolume(Float(volume))
        UserDefaults.standard.set(volume, forKey: "chirpVolume")
    }

    func previewChirp() { receiver.preview(startTone) }

    func setStartTone(_ tone: Tone) {
        startTone = tone
        UserDefaults.standard.set(tone.rawValue, forKey: "startTone")
        receiver.setStartTone(tone)
        receiver.preview(tone)
    }

    func setRequireApproval(_ on: Bool) {
        requireApproval = on
        UserDefaults.standard.set(on, forKey: "requireApproval")
        if on { approvedUntil.removeAll(); heldAudio.removeAll() } else { clearRequestsIfInactive() }
        refreshGate()
        sendHeartbeat()   // let teammates see the change immediately
    }

    func setCalendarEnabled(_ on: Bool) {
        calendarEnabled = on
        UserDefaults.standard.set(on, forKey: "calendarEnabled")
        if on { calendar.connect() } else { calendar.stop() }
    }

    private func setMeetingActive(_ active: Bool) {
        meetingActive = active
        if active { approvedUntil.removeAll(); heldAudio.removeAll() } else { clearRequestsIfInactive() }
        refreshGate()
        sendHeartbeat()   // let teammates see the change immediately
    }

    private func clearRequestsIfInactive() {
        guard !approvalActive else { return }
        hideRequestPopup?()
        pendingRequests.removeAll()
        heldAudio.removeAll()
    }

    // MARK: - Network changes

    /// The Mac moved to another network (someone joined the office Wi-Fi after
    /// launching at home). Our own address changed, every peer address we knew is
    /// from the old subnet, and the presence we were showing is meaningless — so
    /// start again and go looking.
    private func handleNetworkChange() {
        myAddresses = localIPv4Addresses()

        // Presence was measured on a network we are no longer on.
        lastSeen.removeAll()
        peerBusy.removeAll()
        discoveredPeers.removeAll()
        pendingTests.removeAll()

        // Drop any saved teammate that is now one of our own addresses (the new
        // network can hand us an IP a teammate used to have).
        for ip in known.keys where isSelf(ip) {
            known.removeValue(forKey: ip)
            userNamed.remove(ip)
        }
        saveKnownPeers()
        rebuildPeers()
        presenceTick &+= 1

        flashStatus("Network changed. Finding teammates…", seconds: 6)

        // Announce ourselves on the new network, then sweep it. Peers that reply from
        // a new address get migrated automatically by `healAddress`.
        sendHeartbeat()
        broadcast.updateName(myName)
        scanForPeers()
    }

    // MARK: - Diagnostics

    /// The address we are actually sending to for this teammate.
    func address(of peer: Peer) -> String { ipKey(from: peer.id) }

    /// Send a probe and report whether the teammate answers. This separates the two
    /// reasons one-way audio happens: we are sending to the wrong address, or their
    /// Mac is refusing our packets (macOS firewall set to block incoming).
    func testConnection(_ peer: Peer) {
        let ip = ipKey(from: peer.id)
        pendingTests[ip] = Date()
        flashStatus("Testing \(peer.name)…", seconds: 4)
        sendControl(Networker.probe, toIP: ip)

        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self = self, self.pendingTests.removeValue(forKey: ip) != nil else { return }
            self.flashStatus("✗ No reply from \(peer.name) (\(ip))", seconds: 8)
            self.showToast?("\(peer.name) didn't answer. Check their firewall or IP", "info")
        }
    }

    private func noteTestReply(ip: String) {
        guard pendingTests.removeValue(forKey: ip) != nil else { return }
        let name = peerName(ip)
        flashStatus("✓ \(name) is reachable", seconds: 5)
        showToast?("✓ Two-way link with \(name) is working", "info")
    }

    /// A teammate's IP can change when their Mac reconnects to Wi-Fi, leaving us
    /// talking to an address nobody is listening on — which looks exactly like
    /// one-way audio. If someone answers from a new address under a name we already
    /// know, and the old address has gone quiet, move them across.
    private func healAddress(ip: String, name: String?) {
        guard let name = name, !name.isEmpty, known[ip] == nil else { return }
        guard let stale = known.first(where: { $0.value.name == name && $0.key != ip }) else { return }
        let quiet = Date().timeIntervalSince(lastSeen[stale.key] ?? .distantPast)
        guard quiet > 10 else { return }        // old address still alive — leave it

        let wasUserNamed = userNamed.contains(stale.key)
        known.removeValue(forKey: stale.key)
        userNamed.remove(stale.key)
        if wasUserNamed { userNamed.insert(ip) }
        setPeer(ip: ip, name: name)
        migrateGroupMembership(from: stale.key, to: ip)
        flashStatus("\(name) moved to \(ip)", seconds: 5)
    }

    // MARK: - Discovery

    /// Sweep the local network for teammates using unicast probes — this works on
    /// networks where mDNS multicast and broadcast are both blocked.
    func scanForPeers() {
        guard !isScanning else { return }
        isScanning = true
        discoveredPeers.removeAll()
        flashStatus("Searching the network…", seconds: 6)
        var payload = Data([Networker.probe])
        payload.append(myName.data(using: .utf8) ?? Data())
        scanner.scan(payload: payload, port: Networker.audioPort.rawValue)
    }

    /// Record someone found on the network. They stay in the "found" list until the
    /// user chooses to add them, so discovery never clutters the team list.
    private func noteCandidate(ip: String, name: String?) {
        guard !ip.isEmpty, !isSelf(ip), known[ip] == nil else { return }
        let display = (name?.isEmpty == false) ? name! : ip
        let peer = Peer(id: "peer:\(ip)", name: display,
                        endpoint: endpoint(forHostString: ip), removable: true)
        if let i = discoveredPeers.firstIndex(where: { $0.id == peer.id }) {
            if discoveredPeers[i].name != display { discoveredPeers[i] = peer }
        } else {
            discoveredPeers.append(peer)
        }
    }

    /// Hide the discovery results without adding anyone.
    func dismissDiscovered() {
        discoveredPeers.removeAll()
    }

    /// Move a found teammate into the team list.
    func addDiscovered(_ peer: Peer) {
        setPeer(ip: ipKey(from: peer.id), name: peer.name)
        discoveredPeers.removeAll { $0.id == peer.id }
    }

    // MARK: - Peers (manual / auto / broadcast)

    func addManualPeer(_ rawIP: String, name rawName: String = "") {
        let ip = rawIP.trimmingCharacters(in: .whitespaces)
        guard !ip.isEmpty else { return }
        let name = rawName.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { userNamed.insert(ip) }
        let display = name.isEmpty ? (known[ip]?.name ?? ip) : name
        setPeer(ip: ip, name: display)
    }

    func rename(_ peer: Peer, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let ip = ipKey(from: peer.id)
        userNamed.insert(ip)
        setPeer(ip: ip, name: name)
    }

    func removePeer(_ peer: Peer) {
        let ip = ipKey(from: peer.id)
        known.removeValue(forKey: ip)
        userNamed.remove(ip)
        saveKnownPeers()
        rebuildPeers()
    }

    private func learnPeer(ip: String, name: String?) {
        let display: String
        if userNamed.contains(ip) {
            display = known[ip]?.name ?? ip
        } else {
            display = (name?.isEmpty == false) ? name! : (known[ip]?.name ?? ip)
        }
        if known[ip]?.name == display { return }
        setPeer(ip: ip, name: display)
    }

    /// Is this address one of ours?
    private func isSelf(_ ip: String) -> Bool { myAddresses.contains(ip) }

    private func setPeer(ip: String, name: String) {
        guard !isSelf(ip) else { return }   // don't add ourselves
        known[ip] = Peer(id: "peer:\(ip)",
                         name: name,
                         endpoint: endpoint(forHostString: ip),
                         removable: true)
        discoveredPeers.removeAll { $0.id == "peer:\(ip)" }   // now on the team
        saveKnownPeers()
        rebuildPeers()
        sendHeartbeat()   // say hello so presence resolves right away
    }

    private func peerName(_ ip: String) -> String { known[ip]?.name ?? ip }

    private func ipKey(from id: String) -> String {
        id.replacingOccurrences(of: "peer:", with: "")
    }

    private func endpoint(forHostString ip: String) -> NWEndpoint {
        NWEndpoint.hostPort(host: NWEndpoint.Host(ip), port: Networker.audioPort)
    }

    private func ip(of endpoint: NWEndpoint) -> String {
        if case let .hostPort(host, _) = endpoint { return hostString(host) }
        return "\(endpoint)"
    }

    private func hostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let a): return "\(a)".components(separatedBy: "%").first ?? "\(a)"
        case .ipv6(let a): return "\(a)"
        case .name(let n, _): return n
        @unknown default: return "\(host)"
        }
    }

    private func rebuildPeers() {
        var seen = Set<String>()
        var out: [Peer] = []
        for p in Array(known.values) where !seen.contains(p.id) {
            seen.insert(p.id)
            out.append(p)
        }
        peers = out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Persistence

    private func saveKnownPeers() {
        let dict = known.reduce(into: [String: String]()) { $0[$1.key] = $1.value.name }
        UserDefaults.standard.set(dict, forKey: knownKey)
        UserDefaults.standard.set(Array(userNamed), forKey: namedKey)
    }

    private func loadKnownPeers() {
        if let named = UserDefaults.standard.array(forKey: namedKey) as? [String] {
            userNamed = Set(named)
        }
        guard let dict = UserDefaults.standard.dictionary(forKey: knownKey) as? [String: String] else { return }
        for (ip, name) in dict where !isSelf(ip) {   // drop stale self-entries
            known[ip] = Peer(id: "peer:\(ip)",
                             name: name,
                             endpoint: endpoint(forHostString: ip),
                             removable: true)
        }
        saveKnownPeers()
        // Publish them straight away. Without this the saved team stayed invisible
        // until some other action rebuilt the list — and because `currentTargets()`
        // reads `peers`, talking reached nobody at all.
        rebuildPeers()
    }
}
