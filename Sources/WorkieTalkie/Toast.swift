import AppKit
import SwiftUI

/// The popup that appears under the menu-bar icon when somebody talks or knocks.
///
/// It used to be a line of plain system-coloured text, which is easy to miss at the
/// top of a busy screen — the one moment the app most needs to be noticed. It is now
/// a card in the palette's own colours, with the speaker's avatar and an equaliser
/// driven by the voice actually coming out of the speakers.
final class ToastPresenter {
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?

    /// Show a popup anchored beneath `statusItem`'s button. `model` is passed through
    /// so the card can take the current palette and the live voice level.
    func show(name: String, kind: ToastKind, model: AppModel,
              near statusItem: NSStatusItem?, duration: TimeInterval) {
        dismissWork?.cancel()
        panel?.orderOut(nil)

        let hosting = NSHostingView(rootView: ToastCard(name: name, kind: kind)
                                                .environmentObject(model))
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)

        let panel = NSPanel(contentRect: hosting.frame,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Position under the menu bar icon (fall back to the top-right corner).
        let size = hosting.frame.size
        if let button = statusItem?.button, let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            panel.setFrameTopLeftPoint(NSPoint(x: rect.midX - size.width / 2, y: rect.minY - 6))
        } else if let screen = NSScreen.main {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.frame.maxX - size.width - 20,
                                               y: screen.frame.maxY - 30))
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    /// Fade the popup out now. Used for popups that last as long as something is
    /// happening — "X is talking" comes down when they stop, not on a timer.
    func dismiss() {
        dismissWork?.cancel()
        dismissWork = nil
        guard let panel = panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil) })
    }
}

enum ToastKind: String {
    case talking, knock, info

    var verb: String { self == .talking ? "is talking" : "knocked you" }
}

/// The card itself.
private struct ToastCard: View {
    let name: String
    let kind: ToastKind
    @EnvironmentObject var model: AppModel

    private var theme: Theme { model.theme }

    var body: some View {
        HStack(spacing: 11) {
            if kind == .info {
                // A plain notice — connection tests and the like. No avatar to show
                // and nothing live to animate.
                Text(name)
                    .font(.system(size: 12.5))
                    .foregroundColor(theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 260, alignment: .leading)
            } else {
                leading

                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                        .lineLimit(1)
                    Text(kind.verb)
                        .font(.system(size: 11))
                        .foregroundColor(theme.accentText)
                }

                if kind == .talking {
                    Equalizer(level: model.receiveLevel, color: theme.accent)
                        .frame(width: 34, height: 20)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.solidBackground)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.accent.opacity(theme.isLight ? 0.16 : 0.13))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.accent.opacity(0.65), lineWidth: 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(minWidth: kind == .info ? 0 : 190)
    }

    /// Avatar for a voice, a waving hand for a knock — both inside a ring that
    /// breathes, so the card reads as live rather than as a stuck label.
    private var leading: some View {
        ZStack {
            PulseRing(color: theme.accent, active: kind == .talking)
                .frame(width: 38, height: 38)
            if kind == .talking {
                Avatar(name: name, theme: theme, size: 30, presence: nil)
            } else {
                ZStack {
                    Circle().fill(theme.accent)
                    Text("👋").font(.system(size: 15))
                }
                .frame(width: 30, height: 30)
            }
        }
        .frame(width: 38, height: 38)
    }
}

/// A ring that expands and fades, the way a live indicator does.
private struct PulseRing: View {
    let color: Color
    let active: Bool

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let phase = active ? (t.truncatingRemainder(dividingBy: 1.6)) / 1.6 : 0
            Circle()
                .stroke(color.opacity(active ? (1 - phase) * 0.7 : 0.35), lineWidth: 2)
                .scaleEffect(active ? 0.78 + CGFloat(phase) * 0.3 : 0.82)
        }
    }
}

/// Five bars that ride the incoming voice. The level sets the overall height and a
/// slow per-bar oscillation gives the movement between them, so it tracks the speech
/// instead of animating on a timer regardless of what is being said.
private struct Equalizer: View {
    let level: Float
    let color: Color

    private let speeds: [Double] = [7.1, 9.4, 6.3, 10.2, 8.0]
    private let phases: [Double] = [0, 1.7, 0.6, 2.4, 1.1]

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule()
                        .fill(color)
                        .frame(width: 3.5, height: height(i, t))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func height(_ i: Int, _ t: TimeInterval) -> CGFloat {
        let base = CGFloat(min(max(level, 0), 1))
        let wobble = (sin(t * speeds[i] + phases[i]) + 1) / 2      // 0…1
        // A floor of 3pt keeps the bars visible through a pause, so the card still
        // reads as "they are still holding the key" rather than looking dead.
        return 3 + base * (6 + CGFloat(wobble) * 11)
    }
}

#if DEBUG
/// Renders the card on its own so it can be checked without a menu bar.
struct ToastPreview: View {
    let name: String
    let kind: ToastKind
    var body: some View { ToastCard(name: name, kind: kind).padding(16) }
}
#endif
