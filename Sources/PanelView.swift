import AppKit
import SwiftUI

// Command Line Tools ship the State property wrapper, not the SwiftUIMacros plugin that `@State` needs.
private typealias Stored<Value> = State<Value>

private enum Palette {
    static let brown = Color(red: 0.55, green: 0.30, blue: 0.13)
    /// Darker than clay so white text on it passes 4.5:1.
    static let copper = Color(red: 0.69, green: 0.361, blue: 0.188)
}

struct PanelView: View {
    @ObservedObject var store: ProfileStore
    @Stored private var adding = false
    @Stored private var showSettings = false
    @Stored private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let notice = store.notice {
                noticeBanner(notice)
            }
            banners
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !store.visibleSessions.isEmpty {
                        HandoffCard(store: store)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 4)
                    } else if store.loadingSessions {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Looking up recent conversations…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 4)
                    }
                    Text("Accounts")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .padding(.bottom, 6)
                    if !store.didResolveTools && store.profiles.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Looking for Claude…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    } else {
                        VStack(spacing: 4) {
                            ForEach(store.profiles) { profile in
                                AccountRow(store: store, profile: profile)
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                    if adding || store.profiles.count <= 1 {
                        addSection
                    }
                }
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: ContentHeight.self, value: proxy.size.height)
                })
            }
            .frame(height: min(max(contentHeight, 40), 520))
            .onPreferenceChange(ContentHeight.self) { contentHeight = $0 }

            if showSettings {
                Divider()
                settings
            }
            Divider()
            footer
        }
        .frame(width: 400)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { store.refresh() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            BesideMark(size: 24)
            Text("Beside")
                .font(.system(size: 14, weight: .semibold))
            Spacer(minLength: 8)
            if store.profiles.count > 1 {
                Text("\(store.profiles.count) accounts")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                store.refresh()
            } label: {
                if store.refreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(.borderless)
            .disabled(store.refreshing)
            .help("Refresh accounts")
            .accessibilityLabel("Refresh accounts")
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var banners: some View {
        if store.didResolveTools && store.claudeAppURL == nil {
            banner("Install Claude Desktop to open the Code tab. Terminal still works if the claude command is installed.")
        }
        if store.didResolveTools && store.claudeBinary == nil {
            banner("The claude command is not on your PATH, so Terminal and account names stay unavailable.")
        }
    }

    private func banner(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
    }

    private func noticeBanner(_ notice: Notice) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.isError ? Color.red : Color(nsColor: .systemGreen))
                .accessibilityHidden(true)
            Text(notice.text)
                .font(.caption)
                .foregroundStyle(notice.isError ? Color.red : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                store.notice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss message")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (notice.isError ? Color.red : Color.primary).opacity(notice.isError ? 0.12 : 0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var addSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.profiles.count <= 1 {
                Text("Add a second account")
                    .font(.system(size: 13, weight: .semibold))
            }
            HStack(spacing: 8) {
                TextField("Profile name", text: $store.draftName, prompt: Text("work"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submitDraft)
                Button("Add", action: submitDraft)
                    .disabled(store.busy || store.draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if store.profiles.count <= 1 {
                Text("Default is the login already on this Mac. Name the second one, then sign in once in the window that opens. Pick its org there too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(store.profiles.count <= 1 ? 12 : 0)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(store.profiles.count <= 1 ? 0.04 : 0))
        )
        .padding(.horizontal, store.profiles.count <= 1 ? 12 : 14)
        .padding(.top, 10)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                settingsRow("Terminal app", detail: "Used by the Terminal button, and by Continue when set to Terminal.") {
                    Picker("Terminal app", selection: $store.terminal) {
                        ForEach(store.availableTerminals) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
                Divider().padding(.leading, 12)
                settingsRow("Continue opens in", detail: "Where Continue reopens a conversation on the other account.") {
                    Picker("Continue opens in", selection: $store.continueInTerminal) {
                        Text("Desktop").tag(false)
                        Text("Terminal").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
                Divider().padding(.leading, 12)
                settingsRow("Show btw conversations", detail: "Side questions asked during another conversation.") {
                    Toggle("Show btw conversations", isOn: $store.showBtw)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                }
                Divider().padding(.leading, 12)
                settingsRow("Open at login", detail: store.loginItemNote) {
                    Toggle("Open at login", isOn: Binding(
                        get: { store.loginItemEnabled },
                        set: { store.setLoginItem($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )

            HStack {
                Spacer()
                Button("Quit Beside") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func settingsRow<Control: View>(_ title: String, detail: String?, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            if store.profiles.count > 1 {
                Button(adding ? "Cancel" : "+ Add account") { adding.toggle() }
                    .foregroundStyle(Palette.brown)
                    .fontWeight(.semibold)
            }
            Spacer()
            Button(showSettings ? "Done" : "Settings") { showSettings.toggle() }
        }
        .buttonStyle(.borderless)
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func submitDraft() {
        let name = store.draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !store.busy else { return }
        store.create(name: name)
        adding = false
    }
}

private struct BesideMark: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: Logo.badge(size: size))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct ContentHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct FilledButton: ButtonStyle {
    var fill: Color
    var text: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(text)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}

/// Conversations live on this Mac, so any of them can reopen on any account. Pick the account and the
/// conversation, then Continue.
private struct HandoffCard: View {
    @ObservedObject var store: ProfileStore
    @Stored private var pickedTarget: String?
    @Stored private var pickedSession: String?
    @Stored private var showOlder = false

    private var list: [ClaudeSession] { store.visibleSessions }

    private var session: ClaudeSession? {
        list.first { $0.transcript == pickedSession } ?? list.first
    }

    /// The picked account, else the first one the conversation was not last used on.
    private var target: Profile? {
        guard store.profiles.count > 1 else { return nil }
        if let picked = store.profiles.first(where: { $0.name == pickedTarget }) { return picked }
        let last = session?.sourceProfile
        return store.profiles.first { $0.name != last } ?? store.profiles.first
    }

    private var canContinue: Bool {
        !store.busy && (store.claudeBinary != nil || store.claudeAppURL != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let session {
                conversationRow(session)
                if showOlder {
                    olderList
                }
            }
            if store.profiles.count > 1 {
                targetPicker
            }
            if let session {
                if let target {
                    Button("Continue on \(target.displayName)") {
                        store.continueElsewhere(session, on: target)
                    }
                    .buttonStyle(FilledButton(fill: Palette.copper, text: .white))
                    .disabled(!canContinue)
                    .help("Reopen this conversation on \(target.displayName). The next messages bill to that account.")
                } else {
                    Text("Add a second account below to continue this conversation there when this one hits its limit.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Up to four accounts fit side by side. More go in a menu.
    @ViewBuilder
    private var targetPicker: some View {
        if store.profiles.count <= 4 {
            HStack(spacing: 3) {
                ForEach(store.profiles) { profile in
                    let selected = profile.name == target?.name
                    Button {
                        pickedTarget = profile.name
                    } label: {
                        Text(profile.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(selected ? Palette.copper : Color.clear, lineWidth: 1.5)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityLabel("Continue on \(profile.displayName)")
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            Picker("Continue on", selection: Binding(
                get: { target?.name ?? "" },
                set: { pickedTarget = $0 }
            )) {
                ForEach(store.profiles) { profile in
                    Text(profile.displayName).tag(profile.name)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    private func conversationRow(_ session: ClaudeSession) -> some View {
        Button {
            if list.count > 1 { showOlder.toggle() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bubble.left")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(detail(for: session))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if list.count > 1 {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(list.count > 1 ? "Pick another recent conversation" : "")
    }

    private var olderList: some View {
        VStack(spacing: 0) {
            ForEach(list, id: \.transcript) { item in
                Button {
                    pickedSession = item.transcript
                    showOlder = false
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text(detail(for: item))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if item.transcript == session?.transcript {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.copper)
                                .accessibilityLabel("Selected")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func detail(for session: ClaudeSession) -> String {
        let when = Self.relativeTime.localizedString(for: session.modified, relativeTo: Date())
        guard store.profiles.count > 1,
              let last = store.profiles.first(where: { $0.name == session.sourceProfile }) else {
            return "\(session.projectLabel) · \(when)"
        }
        return "\(session.projectLabel) · last on \(last.displayName) · \(when)"
    }

    private static let relativeTime: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
}

private struct AccountRow: View {
    @ObservedObject var store: ProfileStore
    let profile: Profile
    @Stored private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(store.isDesktopOpen(profile) ? Color(nsColor: .systemGreen) : Color.secondary.opacity(0.35))
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(store.isDesktopOpen(profile) ? "Desktop open" : "Desktop closed")
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(profile.displayName)
                            .font(.system(size: 13, weight: .semibold))
                        if let org = store.auth[profile.name]?.org {
                            Text(org)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .help("Terminal bills to this org.")
                        }
                        if store.isDesktopOpen(profile) {
                            Text("Open")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color(nsColor: .systemGreen))
                        }
                    }
                    if terminalSignedOut {
                        HStack(spacing: 6) {
                            Text("Terminal not signed in")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Sign in") { store.openTerminal(profile) }
                                .buttonStyle(.borderless)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.brown)
                                .help("Opens Claude in Terminal on this account. Sign in there and pick the org on the browser page, then refresh.")
                        }
                    } else {
                        Text(Rules.statusLine(
                            for: withoutOrg(store.auth[profile.name]),
                            pending: store.authPending.contains(profile.name),
                            cliInstalled: store.claudeBinary != nil
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 0) {
                    Button {
                        store.openDesktop(profile)
                    } label: {
                        if store.launching.contains(profile.id) {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "macwindow")
                                .foregroundStyle(store.isDesktopOpen(profile) ? Color(nsColor: .systemGreen) : .primary)
                        }
                    }
                    .buttonStyle(SegmentButton())
                    .disabled(store.claudeAppURL == nil || store.launching.contains(profile.id))
                    .help(store.isDesktopOpen(profile)
                        ? "Shows this account's Claude Desktop window."
                        : "Opens Claude Desktop on this account, including the Code tab.")
                    .accessibilityLabel(store.isDesktopOpen(profile)
                        ? "Show Desktop window for \(profile.displayName)"
                        : "Open Desktop on \(profile.displayName)")
                    SegmentDivider()
                    Button {
                        store.openTerminal(profile)
                    } label: {
                        Image(systemName: "terminal")
                    }
                    .buttonStyle(SegmentButton())
                    .disabled(store.claudeBinary == nil)
                    .help("Opens the claude command in a new terminal, signed in to this account.")
                    .accessibilityLabel("Open Terminal on \(profile.displayName)")
                    SegmentDivider()
                    Menu {
                        if store.isDesktopOpen(profile) {
                            Button("Quit \(profile.displayName) window") { store.quitDesktop(profile) }
                            Divider()
                        }
                        Button("Get cloud token…") { store.cloudToken(for: profile) }
                            .disabled(store.claudeBinary == nil)
                        Button("Copy launch command") { store.copyCommand(for: profile) }
                        Button("Reveal config folder") { store.reveal(profile) }
                        if !profile.isDefault {
                            Button("Link shared files from Default") { store.relink(profile) }
                            Divider()
                            Button("Delete profile", role: .destructive) {
                                store.pendingDelete = profile.name
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 30, height: 24)
                    .accessibilityLabel("More actions for \(profile.displayName)")
                }
                .font(.system(size: 12, weight: .medium))
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if store.orgMismatch.contains(profile.name) {
                Label("The Desktop window is on a different org than Terminal, so they bill to different places. Switch it from the account menu at the bottom left of the window.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.pendingDelete == profile.name {
                Text("Delete \(profile.displayName)? This removes its folder, its Desktop window data, and the claude-\(profile.name) shortcut. Default stays.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Delete", role: .destructive) { store.delete(profile) }
                        .disabled(store.busy)
                    Button("Cancel") { store.pendingDelete = nil }
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(hovered || store.isDesktopOpen(profile) ? 0.05 : 0))
        )
        .onHover { hovered = $0 }
    }

    /// Desktop and Terminal sign in separately; this is the Terminal side only.
    private var terminalSignedOut: Bool {
        guard let snapshot = store.auth[profile.name] else { return false }
        return !snapshot.loggedIn && !snapshot.failed
    }

    private func withoutOrg(_ snapshot: AuthSnapshot?) -> AuthSnapshot? {
        guard var snapshot else { return nil }
        snapshot.org = nil
        return snapshot
    }
}

/// One part of the joined Desktop | Terminal | more control in an account row.
private struct SegmentButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SegmentBody(configuration: configuration)
    }

    private struct SegmentBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @Stored private var hovered = false

        var body: some View {
            configuration.label
                .frame(width: 30, height: 24)
                .contentShape(Rectangle())
                .background(Color.primary.opacity(configuration.isPressed ? 0.14 : hovered && enabled ? 0.07 : 0))
                .opacity(enabled ? 1 : 0.4)
                .onHover { hovered = $0 }
        }
    }
}

private struct SegmentDivider: View {
    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 14)
    }
}
