import SwiftUI
import AppKit

/// Settings as a second screen inside the menu-bar panel rather than a window.
///
/// A separate window was the wrong shape for this app twice over: it opened away
/// from the thing it was changing, and it meant the panel had to be pinned open
/// artificially so theme edits could be seen. Here the panel *is* the preview.
struct SettingsPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var tab: Tab = .general

    private var theme: Theme { model.theme }

    enum Tab: String, CaseIterable, Identifiable {
        case general, appearance, sound, interruptions, about
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general:       return "General"
            case .appearance:    return "Appearance"
            case .sound:         return "Sound"
            case .interruptions: return "Interruptions"
            case .about:         return "About"
            }
        }

        var icon: String {
            switch self {
            case .general:       return "gearshape.fill"
            case .appearance:    return "paintbrush.fill"
            case .sound:         return "speaker.wave.2.fill"
            case .interruptions: return "hand.raised.fill"
            case .about:         return "info.circle.fill"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabStrip
                .padding(.horizontal, 12)
                .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch tab {
                    case .general:       generalPane
                    case .appearance:    appearancePane
                    case .sound:         soundPane
                    case .interruptions: interruptionsPane
                    case .about:         AboutView(compact: true, theme: theme)
                                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
            .frame(maxHeight: 430)
        }
        .frame(width: 320)
    }

    // MARK: - Chrome

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                model.show(.team)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .bold))
                    Text("Back")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(theme.accentText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to Workie Talkie")

            Spacer()

            Text(tab.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.primaryText)

            Spacer()

            // Balances the back button so the title sits honestly in the middle.
            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    /// Five icons in a segmented track — every pane is one click away, which suits a
    /// panel far better than a sidebar would at this width.
    private var tabStrip: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { item in
                Button {
                    tab = item
                } label: {
                    Image(systemName: item.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(tab == item ? theme.onAccent : theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(tab == item ? theme.accent : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.title)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.surface)
        )
    }

    // MARK: - General

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            NameField()
            rule
            group("Startup") {
                Toggle(isOn: Binding(get: { model.launchAtLogin },
                                     set: { model.setLaunchAtLogin($0) })) {
                    Text("Launch at login").font(.system(size: 12))
                        .foregroundColor(theme.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).tint(theme.accent)
                caption("Keeps you reachable without having to remember to open the app.")
            }
            rule
            group("Reset") {
                Button("Reset everything…") { confirmReset() }
                    .controlSize(.small)
                caption("Forgets your name, every teammate and all settings. Deleting the app does not do this on its own, because macOS keeps preferences separately, so use this if a reinstall came back with old teammates or stale addresses.")
            }
        }
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset Workie Talkie?"
        alert.informativeText = "Your name, all teammates and every setting will be forgotten. This cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            model.resetAllData()
        }
    }

    // MARK: - Appearance

    private var appearancePane: some View {
        group("Palette") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                      alignment: .leading, spacing: 10) {
                ForEach(Theme.allCases) { t in
                    ThemeSwatch(theme: t, isSelected: model.theme == t) {
                        model.setTheme(t)
                    }
                }
            }
            caption(model.theme.blurb)
        }
    }

    // MARK: - Sound

    private var soundPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            group("Start beep volume") {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill")
                        .font(.system(size: 10)).foregroundColor(theme.secondaryText)
                    Slider(
                        value: Binding(get: { model.chirpVolume },
                                       set: { model.updateChirpVolume($0) }),
                        in: 0...1,
                        onEditingChanged: { editing in if !editing { model.previewChirp() } }
                    )
                    .controlSize(.small)
                    .tint(theme.accent)
                    Text("\(Int(model.chirpVolume * 100))%")
                        .font(.system(size: 11)).monospacedDigit()
                        .foregroundColor(theme.secondaryText)
                        .frame(width: 34, alignment: .trailing)
                }
                caption("Release the slider to hear it. The end sound's volume is fixed.")
            }

            rule

            group("Start sound") {
                tonePicker(Tone.starts, selected: model.startTone) { model.setStartTone($0) }
                caption("Picking one plays it straight away, so you choose by ear. Signature is the radio sound Workie Talkie shipped with. The sound that closes a transmission is fixed, so the same “over” reads the same on everyone's machine.")
            }
        }
    }

    /// Tone chips rather than a dropdown: they all fit, and picking one plays it —
    /// so choosing a sound is done by listening rather than by reading its name.
    private func tonePicker(_ tones: [Tone], selected: Tone,
                            _ pick: @escaping (Tone) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3),
                  spacing: 6) {
            ForEach(tones) { tone in
                Button { pick(tone) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: selected == tone ? "speaker.wave.2.fill" : "play.fill")
                            .font(.system(size: 8, weight: .bold))
                        Text(tone.displayName)
                            .font(.system(size: 11, weight: selected == tone ? .semibold : .regular))
                            .lineLimit(1)
                    }
                    .foregroundColor(selected == tone ? theme.onAccent : theme.primaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selected == tone ? theme.accent : theme.surface)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(selected == tone ? "Currently selected" : "Pick and hear it")
            }
        }
    }

    // MARK: - Interruptions

    private var interruptionsPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            group("Incoming voice") {
                Toggle(isOn: Binding(get: { model.requireApproval },
                                     set: { model.setRequireApproval($0) })) {
                    Text("Ask before anyone reaches me").font(.system(size: 12))
                        .foregroundColor(theme.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).tint(theme.accent)
                caption("Off: teammates' voices play straight away, like a real walkie-talkie. On: nobody is heard until you say yes, and whatever they said while waiting plays back the moment you allow it. You're asked once per person; that pass lapses after 10 minutes of quiet.")
            }

            rule

            group("Calendar") {
                Toggle(isOn: Binding(get: { model.calendarEnabled },
                                     set: { model.setCalendarEnabled($0) })) {
                    Text("Ask automatically during meetings").font(.system(size: 12))
                        .foregroundColor(theme.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.small).tint(theme.accent)

                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(calendarStatus)
                        .font(.system(size: 11)).foregroundColor(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.calendarEnabled && !model.calendarAuthorized {
                        Button("Open Privacy Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .font(.system(size: 11)).buttonStyle(.link)
                    }
                }
                caption("During a meeting, teammates have to ask before they can talk into your ears. When it ends, everything goes back to normal on its own.")
            }
        }
    }

    // MARK: - Bits

    @ViewBuilder
    private func group<Content: View>(_ title: String,
                                      @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .bold)).kerning(0.8)
                .foregroundColor(theme.tertiaryText)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5)).foregroundColor(theme.tertiaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var rule: some View {
        Rectangle().fill(theme.separator).frame(height: 1)
    }

    private var statusColor: Color {
        if !model.calendarEnabled { return theme.presence(.offline) }
        if model.meetingActive { return theme.liveRed }
        return model.calendarAuthorized ? theme.presence(.available) : theme.presence(.busy)
    }

    private var calendarStatus: String {
        if !model.calendarEnabled { return "Not connected" }
        if !model.calendarAuthorized { return "Calendar access not granted —" }
        return model.meetingActive ? "In a meeting — asking on your behalf"
                                  : "Connected — no meeting right now"
    }
}

/// Display-name editor with save confirmation.
private struct NameField: View {
    @EnvironmentObject var model: AppModel
    @State private var draft = ""
    @State private var showSaved = false
    @FocusState private var focused: Bool

    private var theme: Theme { model.theme }

    private var changed: Bool {
        let t = draft.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t != model.myName
    }

    private func save() {
        guard changed else { return }
        model.updateMyName(draft)
        draft = model.myName
        focused = false
        showSaved = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { showSaved = false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("YOUR NAME")
                .font(.system(size: 9.5, weight: .bold)).kerning(0.8)
                .foregroundColor(theme.tertiaryText)
            HStack(spacing: 6) {
                TextField("Your name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .focused($focused)
                    .onSubmit(save)
                Button("Save", action: save)
                    .controlSize(.small)
                    .disabled(!changed)
            }
            HStack(spacing: 4) {
                if showSaved {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(theme.presence(.available))
                    Text("Saved. Teammates will see “\(model.myName)”")
                        .font(.system(size: 10.5))
                        .foregroundColor(theme.presence(.available))
                } else {
                    Text("This is how teammates see you in their list.")
                        .font(.system(size: 10.5)).foregroundColor(theme.tertiaryText)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: showSaved)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { draft = model.myName }
    }
}

/// A miniature of the panel in a given palette — background, a couple of rows and
/// the talk key — used as the palette's picker button. Drawn from the same tokens
/// as the real panel, so what you see is what you get.
struct ThemeSwatch: View {
    let theme: Theme
    let isSelected: Bool
    let action: () -> Void

    /// The palette currently in force, so the label reads against the panel it
    /// happens to be sitting on rather than against its own swatch.
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                preview
                    .frame(height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isSelected ? model.theme.accent
                                               : model.theme.separator,
                                    lineWidth: isSelected ? 2 : 1)
                    )

                Text(theme.displayName)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? model.theme.primaryText
                                                : model.theme.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .help(theme.blurb)
    }

    private var preview: some View {
        VStack(spacing: 3) {
            miniRow("Nikhil", 0.62)
            miniRow("Maya", 0.44)
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(theme.talkButtonFill(isTalking: false))
                .frame(height: 9)
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background ?? Color(NSColor.textBackgroundColor))
    }

    /// One faked teammate row: tinted avatar disc plus a name bar.
    private func miniRow(_ name: String, _ width: CGFloat) -> some View {
        HStack(spacing: 3.5) {
            Circle()
                .fill(theme.avatarFill(for: name, offline: false))
                .frame(width: 8, height: 8)
            GeometryReader { geo in
                Capsule()
                    .fill(theme.primaryText.opacity(0.5))
                    .frame(width: geo.size.width * width, height: 3.5)
                    .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 8)
        }
    }
}
