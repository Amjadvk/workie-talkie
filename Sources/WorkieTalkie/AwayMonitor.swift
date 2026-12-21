import AppKit

/// Is anybody actually at this Mac?
///
/// The app kept playing voice and knocks into an empty room: a locked screen, a
/// screensaver or a sleeping display all leave the process running and the UDP socket
/// open, so nothing in the audio path ever knew the difference. macOS posts all of
/// these, they just have to be listened for — lock and screensaver on the
/// *distributed* notification centre, sleep and wake on `NSWorkspace`'s own.
final class AwayMonitor {
    /// Fired on the main thread whenever the answer changes.
    var onChange: ((Bool) -> Void)?

    /// True when the screen is locked, the screensaver is up, the display has gone to
    /// sleep, or the machine is on its way to sleep.
    private(set) var isAway = false {
        didSet { if isAway != oldValue { onChange?(isAway) } }
    }

    private var screenLocked = false
    private var screensaverUp = false
    private var displayAsleep = false
    private var systemAsleep = false

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var distributedTokens: [NSObjectProtocol] = []

    func start() {
        let distributed = DistributedNotificationCenter.default()
        // Lock and screensaver are only published on the distributed centre. They are
        // undocumented but long-standing, and there is no supported alternative for a
        // non-sandboxed menu-bar app; if a name ever stops firing the app simply
        // behaves as it did before, which is why each flag is tracked separately.
        observeDistributed("com.apple.screenIsLocked") { [weak self] in self?.screenLocked = true }
        observeDistributed("com.apple.screenIsUnlocked") { [weak self] in self?.screenLocked = false }
        observeDistributed("com.apple.screensaver.didstart") { [weak self] in self?.screensaverUp = true }
        observeDistributed("com.apple.screensaver.didstop") { [weak self] in self?.screensaverUp = false }
        _ = distributed

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.screensDidSleepNotification) { [weak self] in
            self?.displayAsleep = true
        }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { [weak self] in
            self?.displayAsleep = false
        }
        observe(workspace, NSWorkspace.willSleepNotification) { [weak self] in
            self?.systemAsleep = true
        }
        observe(workspace, NSWorkspace.didWakeNotification) { [weak self] in
            self?.systemAsleep = false
        }
        // A session that is not "on console" belongs to another logged-in user, or to
        // the login window — either way this Mac is not ours to make noise from.
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in
            self?.screenLocked = true
        }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in
            self?.screenLocked = false
        }

        recompute()
    }

    func stop() {
        for (centre, token) in tokens { centre.removeObserver(token) }
        tokens.removeAll()
        for token in distributedTokens {
            DistributedNotificationCenter.default().removeObserver(token)
        }
        distributedTokens.removeAll()
    }

    deinit { stop() }

    private func observe(_ centre: NotificationCenter, _ name: Notification.Name,
                         _ body: @escaping () -> Void) {
        let token = centre.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            body()
            self?.recompute()
        }
        tokens.append((centre, token))
    }

    private func observeDistributed(_ name: String, _ body: @escaping () -> Void) {
        let token = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(name), object: nil, queue: .main
        ) { [weak self] _ in
            body()
            self?.recompute()
        }
        distributedTokens.append(token)
    }

    private func recompute() {
        isAway = screenLocked || screensaverUp || displayAsleep || systemAsleep
    }
}
