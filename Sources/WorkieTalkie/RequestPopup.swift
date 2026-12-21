import AppKit
import SwiftUI

/// An interactive "X wants to talk" popup anchored under the menu bar icon, with
/// Allow / Decline buttons. Used instead of a system notification so requests feel
/// like they come from Workie Talkie itself.
final class RequestPopup {
    private var panel: NSPanel?
    private var timeoutWork: DispatchWorkItem?

    /// Show the prompt. `onAllow` / `onDecline` fire when the user picks.
    func show(name: String,
              near statusItem: NSStatusItem?,
              onAllow: @escaping () -> Void,
              onDecline: @escaping () -> Void) {
        dismiss()

        let view = RequestPopupView(
            name: name,
            allow: { [weak self] in self?.dismiss(); onAllow() },
            decline: { [weak self] in self?.dismiss(); onDecline() }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)

        let panel = NSPanel(contentRect: hosting.frame,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        if let button = statusItem?.button, let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            panel.setFrameTopLeftPoint(
                NSPoint(x: rect.midX - hosting.frame.width / 2, y: rect.minY - 6)
            )
        } else if let screen = NSScreen.main {
            panel.setFrameTopLeftPoint(
                NSPoint(x: screen.frame.maxX - hosting.frame.width - 20, y: screen.frame.maxY - 30)
            )
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        // Fade out if ignored — the request stays listed in the main panel.
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: work)
    }

    func dismiss() {
        timeoutWork?.cancel()
        timeoutWork = nil
        guard let panel = panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil) })
    }
}

private struct RequestPopupView: View {
    let name: String
    let allow: () -> Void
    let decline: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "bell.badge.fill")
                .font(.title3)
                .foregroundColor(.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text("\(name) wants to talk")
                    .font(.system(size: 13, weight: .semibold))
                Text("Allow to hear their message")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 8)

            Button("Decline", action: decline)
                .controlSize(.small)
            Button("Allow", action: allow)
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(width: 340)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.windowBackgroundColor))
        )
    }
}
