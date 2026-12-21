import AppKit
import SwiftUI
import Combine
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var onboardingWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var spaceMonitor: Any?
    private var receivingWatch: AnyCancellable?
    private let toast = ToastPresenter()
    private let requestPopup = RequestPopup()
    let model = AppModel()

    /// In-app updates from QStore. Starting the updater here means it checks on
    /// launch and then on its own schedule.
    private let updater = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = menuBarIcon()
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover.behavior = .transient
        // Publish the SwiftUI content's size to the popover so it resizes *and*
        // re-anchors when rows or banners appear (otherwise it drifts off the icon).
        let hosting = NSHostingController(rootView: ContentView().environmentObject(model))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        model.revealPanel = { [weak self] in self?.openPopover() }
        model.openAbout = { [weak self] in self?.showAbout() }
        model.refreshAppearance = { [weak self] in self?.applyPopoverAppearance() }
        // Light the menu-bar icon up in the palette colour while a voice is coming in.
        // The popup says who it is; this is what catches the eye at the top of a busy
        // screen, where a grey glyph among twenty other grey glyphs does not.
        receivingWatch = model.$isReceiving
            .removeDuplicates()
            .sink { [weak self] receiving in self?.updateStatusIcon(receiving: receiving) }
        model.showToast = { [weak self] text, rawKind in
            guard let self = self else { return }
            let kind = ToastKind(rawValue: rawKind) ?? .info
            // A "talking" popup stays up for as long as they are speaking and is taken
            // down on their end tick; the long timer is only a safety net for a lost
            // end packet. Everything else is a brief nudge.
            let duration: TimeInterval = kind == .talking ? 300 : 3
            self.toast.show(name: text, kind: kind, model: self.model,
                            near: self.statusItem, duration: duration)
        }
        model.hideToast = { [weak self] in self?.toast.dismiss() }
        model.showRequestPopup = { [weak self] name, allow, decline in
            self?.requestPopup.show(name: name, near: self?.statusItem,
                                    onAllow: allow, onDecline: decline)
        }
        model.hideRequestPopup = { [weak self] in self?.requestPopup.dismiss() }
        model.start()
        installSpacePushToTalk()

        if model.needsOnboarding {
            showOnboarding()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    private func showOnboarding() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 320),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.title = "Welcome"
        window.isReleasedWhenClosed = false
        let view = OnboardingView(onDone: { [weak self] in
            self?.onboardingWindow?.close()
            self?.onboardingWindow = nil
        }).environmentObject(model)
        window.contentViewController = NSHostingController(rootView: view)
        onboardingWindow = window
        bringToFront(window)
    }

    /// Hold the Space bar to talk while the panel is open. Scoped to the app so it
    /// never interferes with typing/scrolling elsewhere; text fields keep their space.
    private func installSpacePushToTalk() {
        spaceMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self = self, self.popover.isShown, self.model.screen == .team,
                  event.keyCode == 49 else { return event }
            // Let text fields (e.g. the add-IP form) receive Space normally.
            if event.window?.firstResponder is NSTextView { return event }

            if event.type == .keyDown {
                if !event.isARepeat { self.model.beginTalking() }
            } else {
                self.model.endTalking()
            }
            return nil   // consume so there's no system beep
        }
    }

    private func openPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        // Opening the panel means they are about to talk — a good moment to put the
        // microphone level right if something has left it low.
        model.ensureInputVolume()
        applyPopoverAppearance()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// Match the popover's material to the theme so its arrow and edges blend in.
    private func applyPopoverAppearance() {
        if model.theme == .system {
            popover.appearance = nil
        } else {
            popover.appearance = NSAppearance(named: model.theme.isLight ? .aqua : .darkAqua)
        }
    }

    private func updateStatusIcon(receiving: Bool) {
        guard let button = statusItem?.button else { return }
        button.image = receiving ? tinted(menuBarIcon(), with: model.theme.accent)
                                 : menuBarIcon()
    }

    /// A coloured copy of the menu-bar glyph. Template images take the menu bar's own
    /// colour, so the copy has to stop being one for the tint to survive.
    private func tinted(_ image: NSImage, with color: Color) -> NSImage {
        let copy = NSImage(size: image.size)
        copy.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSColor(color).set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
        copy.unlockFocus()
        copy.isTemplate = false
        return copy
    }

    /// The bundled walkie-talkie glyph as a template image (adapts to light/dark
    /// menu bars). Falls back to an SF Symbol if the asset is missing.
    private func menuBarIcon() -> NSImage {
        if let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            return image
        }
        return NSImage(systemSymbolName: "dot.radiowaves.left.and.right",
                       accessibilityDescription: "Workie Talkie")!
    }

    /// Left click toggles the panel; right click opens a quick-actions menu.
    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else if popover.isShown {
            popover.performClose(nil)
            model.screen = .team
        } else {
            openPopover()
        }
    }

    private func showContextMenu() {
        popover.performClose(nil)
        let menu = NSMenu()

        let ask = NSMenuItem(title: "Ask before any talks",
                             action: #selector(toggleAskBeforeTalks), keyEquivalent: "")
        ask.target = self
        ask.state = model.requireApproval ? .on : .off
        menu.addItem(ask)

        if model.meetingActive {
            let note = NSMenuItem(title: "In a meeting — asking automatically",
                                  action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }

        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
            .target = self
        menu.addItem(withTitle: "About Workie Talkie", action: #selector(showAbout), keyEquivalent: "")
            .target = self
        menu.addItem(withTitle: "Check for Updates\u{2026}",
                     action: #selector(checkForUpdates), keyEquivalent: "")
            .target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Workie Talkie", action: #selector(quit), keyEquivalent: "q")
            .target = self

        // Attaching the menu makes the next click open it; clear it right after so
        // left-clicks keep toggling the popover.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleAskBeforeTalks() {
        model.setRequireApproval(!model.requireApproval)
    }

    @objc private func menuOpenSettings() { model.show(.settings) }

    @objc private func checkForUpdates() {
        // The app runs as an accessory, so Sparkle's window would open behind
        // everything without this.
        NSApp.activate(ignoringOtherApps: true)
        updater.checkForUpdates(nil)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc func showAbout() {
        if aboutWindow == nil {
            let hosting = NSHostingController(rootView: AboutView())
            let size = hosting.view.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.contentViewController = hosting
            window.title = "About Workie Talkie"
            window.isReleasedWhenClosed = false
            window.setContentSize(size)
            window.center()
            aboutWindow = window
        }
        bringToFront(aboutWindow)
    }

    /// Accessory apps don't get normal activation, so windows can open behind other
    /// apps. Float them and order front regardless to guarantee they're visible.
    private func bringToFront(_ window: NSWindow?) {
        guard let window = window else { return }
        place(window)
        window.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// The display the user is actually working on: the one holding the menu-bar item
    /// they just clicked, else the one under the pointer.
    private func activeScreen() -> NSScreen? {
        if let frame = statusItem?.button?.window?.frame {
            let anchor = NSPoint(x: frame.midX, y: frame.midY)
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(anchor, $0.frame, false) }) {
                return screen
            }
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
    }

    /// Centre a window on the active display — but leave it alone if it is already
    /// there, so a window the user dragged somewhere stays put.
    private func place(_ window: NSWindow) {
        guard let screen = activeScreen() else { return }
        if window.screen === screen { return }
        let visible = screen.visibleFrame
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2,
                                      y: visible.midY - size.height / 2))
    }
}
