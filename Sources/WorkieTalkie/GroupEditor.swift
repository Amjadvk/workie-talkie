import SwiftUI
import AppKit

/// Make or edit a group — a third screen in the panel, reached from the + beside
/// GROUPS and from a group's ••• menu. Same slide-across navigation as Settings, so
/// there is still only ever one window.
struct GroupEditor: View {
    @EnvironmentObject var model: AppModel
    /// Group id being edited, or nil to create a new one.
    let editing: String?

    @State private var name = ""
    @State private var chosen: Set<String> = []
    @State private var loaded = false
    @FocusState private var nameFocused: Bool

    private var theme: Theme { model.theme }
    private var existing: PeerGroup? {
        guard let editing = editing else { return nil }
        return model.groups.first { $0.id == editing }
    }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !chosen.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            nameField
            membersHeader
            memberList
            footer
        }
        .frame(width: 320)
        .onAppear(perform: load)
    }

    /// Fill in from the group being edited. Guarded because `onAppear` can run again
    /// when the panel is re-shown, and that must not wipe what has been typed.
    private func load() {
        guard !loaded else { return }
        loaded = true
        if let group = existing {
            name = group.name
            chosen = Set(group.memberIPs)
        }
        // A brand-new group has nothing to say yet, so the name field takes focus.
        // An existing one does not, so Space still works the moment you come back.
        nameFocused = existing == nil
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { model.show(.team) } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                    Text("Back").font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(theme.accentText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()
            Text(existing == nil ? "New Group" : "Edit Group")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.primaryText)
            Spacer()
            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("NAME")
                .font(.system(size: 9.5, weight: .bold)).kerning(0.8)
                .foregroundColor(theme.tertiaryText)
            TextField("Design team, Standup, Floor 3…", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .focused($nameFocused)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    private var membersHeader: some View {
        HStack(spacing: 6) {
            Text("MEMBERS")
                .font(.system(size: 9.5, weight: .bold)).kerning(0.8)
                .foregroundColor(theme.tertiaryText)
            Spacer()
            Text(chosen.isEmpty ? "Pick at least one" : "\(chosen.count) selected")
                .font(.system(size: 10))
                .foregroundColor(chosen.isEmpty ? theme.tertiaryText : theme.accentText)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 5)
    }

    private var memberList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(model.orderedPeers) { peer in
                    memberRow(peer)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: min(max(CGFloat(model.peers.count) * 36, 80), 260))
    }

    private func memberRow(_ peer: Peer) -> some View {
        let ip = peer.id.replacingOccurrences(of: "peer:", with: "")
        let isOn = chosen.contains(ip)
        return HStack(spacing: 10) {
            Avatar(name: peer.name, theme: theme, size: 26,
                   presence: model.presence(for: peer))
            Text(peer.name)
                .font(.system(size: 12.5))
                .foregroundColor(theme.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15))
                .foregroundColor(isOn ? theme.accent : theme.separator)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isOn ? theme.selectionFill : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isOn { chosen.remove(ip) } else { chosen.insert(ip) }
        }
    }

    private var footer: some View {
        VStack(spacing: 7) {
            Button {
                model.saveGroup(id: editing, name: name, memberIPs: Array(chosen))
                model.show(.team)
            } label: {
                Text(existing == nil ? "Create group" : "Save changes")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.talkButtonLabel(isTalking: false))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(theme.talkButtonFill(isTalking: false))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.4)

            Text("Only you and the people you pick will see this group.")
                .font(.system(size: 10))
                .foregroundColor(theme.tertiaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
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
}
