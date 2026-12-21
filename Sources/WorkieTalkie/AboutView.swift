import SwiftUI

/// App information: what this is, which build you're running, and who made it.
///
/// Everything used to be centred in one narrow column — icon, three version lines,
/// a tagline and a centred paragraph — which reads as a wall. It is now three plain
/// left-aligned blocks: what it is, which copy this is, and who made it.
struct AboutView: View {
    /// Tighter spacing for the Settings pane inside the panel. The standalone About
    /// window sizes itself and can afford to breathe.
    var compact = false
    /// The palette to draw in. `.primary`/`.secondary` resolve against the window's
    /// appearance, not against the panel's background, so on a light palette in a
    /// dark popover this page turned white-on-cream and could not be read. Every
    /// colour here now comes from the palette instead. The standalone About window
    /// passes nothing and gets `.system`, which is the system colours as before.
    var theme: Theme = .system

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }
    /// When the running binary was built — a reliable "which copy is this?" marker
    /// while the app is passed around by hand.
    static var built: String {
        guard let exec = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: exec.path),
              let date = attrs[.modificationDate] as? Date else { return "—" }
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy, HH:mm"
        return f.string(from: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            masthead
            divider
            versionTable
            divider
            credit
        }
        .padding(compact ? 0 : 22)
        .frame(maxWidth: compact ? .infinity : 340, alignment: .leading)
    }

    /// Icon beside the name rather than stacked above it — half the height, and it
    /// gives the block a left edge for everything below to line up with.
    private var masthead: some View {
        HStack(alignment: .top, spacing: 12) {
            appIcon
                .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text("Workie Talkie")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text("A walkie-talkie for teammates on the same Wi-Fi.")
                    .font(.system(size: 11))
                    .foregroundColor(theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    /// Label/value rows. Three centred sentences of near-identical length were the
    /// hardest part of this page to scan; as a small table the eye goes straight to
    /// whichever number it came for.
    private var versionTable: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Version", Self.version)
            row("Build", Self.build)
            row("Built", Self.built)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(theme.secondaryText)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundColor(theme.primaryText)
            Spacer(minLength: 0)
        }
    }

    private var credit: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CREATED BY")
                .font(.system(size: 9.5, weight: .bold))
                .kerning(0.8)
                .foregroundColor(theme.tertiaryText)

            VStack(alignment: .leading, spacing: 1) {
                Text("Amjad").font(.system(size: 13, weight: .semibold))
                    .foregroundColor(theme.primaryText)
                Text("Product Designer, Kochi, India")
                    .font(.system(size: 11)).foregroundColor(theme.secondaryText)
            }

            Text("Workie Talkie started as a personal itch. Reaching a teammate across the room without the ceremony of a call.")
                .font(.system(size: 11))
                .lineSpacing(2.5)
                .foregroundColor(theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    private var divider: some View {
        Rectangle().fill(theme.separator).frame(height: 1)
    }

    private var appIcon: some View {
        Group {
            if let icon = NSImage(named: "AppIcon") ?? bundledIcon() {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "dot.radiowaves.left.and.right").resizable().scaledToFit()
            }
        }
    }

    private func bundledIcon() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") else { return nil }
        return NSImage(contentsOf: url)
    }
}
