import AppKit
import ServiceManagement
import SwiftUI

private enum Outcome<Value: Sendable>: Sendable {
    case success(Value)
    case failure(String)
}

@MainActor
final class ProfileStore: ObservableObject {
    @Published var profiles: [Profile] = []
    @Published var auth: [String: AuthSnapshot] = [:]
    @Published var authPending: Set<String> = []
    @Published var running: [RunningInstance] = []
    @Published var claudeAppURL: URL?
    @Published var claudeBinary: String?
    @Published var pathEnv: String?
    @Published var didResolveTools = false
    @Published var terminal: TerminalKind = .terminal {
        didSet {
            guard !suppressPersist, terminal != oldValue else { return }
            var state = ProfileDisk.loadState(paths)
            state.terminal = terminal.rawValue
            ProfileDisk.saveState(state, paths: paths)
        }
    }
    @Published var notice: Notice? {
        didSet {
            noticeGeneration += 1
            guard let notice, !notice.isError else { return }
            let generation = noticeGeneration
            Task {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if generation == self.noticeGeneration { self.notice = nil }
            }
        }
    }
    /// Off hides conversations named "btw: …", the side questions asked during another conversation.
    @Published var showBtw = false {
        didSet {
            guard !suppressPersist, showBtw != oldValue else { return }
            var state = ProfileDisk.loadState(paths)
            state.showBtw = showBtw
            ProfileDisk.saveState(state, paths: paths)
        }
    }
    /// Where Continue reopens a conversation: the account's Desktop window, or Terminal.
    @Published var continueInTerminal = false {
        didSet {
            guard !suppressPersist, continueInTerminal != oldValue else { return }
            var state = ProfileDisk.loadState(paths)
            state.continueInTerminal = continueInTerminal
            ProfileDisk.saveState(state, paths: paths)
        }
    }
    /// Profiles whose Desktop window is on a different org than their Terminal sign-in.
    @Published var orgMismatch: Set<String> = []
    @Published var refreshing = false
    @Published var busy = false
    @Published var launching: Set<String> = []
    @Published var pendingDelete: String?
    @Published var loginItemEnabled = false
    @Published var loginItemNote: String?
    /// Recent conversations on this Mac, newest first, each once.
    @Published var sessions: [ClaudeSession] = []
    @Published var loadingSessions = false
    @Published var draftName = ""

    let paths: Paths
    private var authGeneration = 0
    private var loadGeneration = 0
    private var sessionGeneration = 0
    private var noticeGeneration = 0
    private var scanning = false
    private var rescan = false
    private var suppressPersist = true
    private var timer: Timer?

    init(paths: Paths = .live()) {
        self.paths = paths
        let state = ProfileDisk.loadState(paths)
        if let kind = TerminalKind(rawValue: state.terminal) {
            terminal = kind
        }
        showBtw = state.showBtw ?? false
        continueInTerminal = state.continueInTerminal ?? false
        suppressPersist = false
        startTimer()
        refresh()
    }

    var availableTerminals: [TerminalKind] {
        Launcher.availableTerminals()
    }

    var anyDesktopOpen: Bool {
        profiles.contains { isDesktopOpen($0) }
    }

    func isDesktopOpen(_ profile: Profile) -> Bool {
        running.contains { instance in
            if let dir = instance.dataDir {
                return Rules.samePath(dir, profile.desktopDataDir)
            }
            return profile.isDefault
        }
    }

    func refresh() {
        refreshing = true
        loadGeneration += 1
        let generation = loadGeneration
        let paths = self.paths
        Task {
            let tools = await Task.detached {
                Launcher.resolveTools(home: paths.home)
            }.value
            let listed = await Task.detached {
                ProfileDisk.list(paths: paths)
            }.value
            guard generation == self.loadGeneration else { return }
            self.claudeAppURL = tools.app
            self.claudeBinary = tools.binary
            self.pathEnv = tools.path
            self.didResolveTools = true
            self.profiles = listed
            let names = Set(listed.map(\.name))
            self.auth = self.auth.filter { names.contains($0.key) }
            let available = Launcher.availableTerminals()
            if !available.contains(self.terminal), let fallback = available.first {
                self.terminal = fallback
            }
            self.refreshing = false
            self.loginItemEnabled = SMAppService.mainApp.status == .enabled
            if SMAppService.mainApp.status == .requiresApproval {
                self.loginItemNote = "Approve Beside in System Settings → General → Login Items."
            }
            self.refreshAuth()
            self.refreshRunning()
            self.loadRecent()
        }
    }

    func refreshRunning() {
        ClaudeURLRelay.claim()
        if scanning {
            rescan = true
            return
        }
        scanning = true
        Task {
            let instances = await Task.detached {
                Launcher.runningInstances()
            }.value
            self.running = instances
            self.scanning = false
            if self.rescan {
                self.rescan = false
                self.refreshRunning()
            }
        }
    }

    func create(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        notice = nil
        let paths = self.paths
        Task {
            let outcome: Outcome<Profile> = await Task.detached {
                do {
                    return .success(try ProfileDisk.create(name: trimmed, paths: paths))
                } catch {
                    return .failure(error.localizedDescription)
                }
            }.value
            self.busy = false
            switch outcome {
            case .failure(let message):
                self.notice = Notice(text: message, isError: true)
            case .success(let profile):
                self.refresh()
                let openedDesktop = self.claudeAppURL != nil
                if openedDesktop {
                    self.openDesktop(profile)
                } else if self.claudeBinary != nil {
                    self.openTerminal(profile)
                }
                if self.draftName.trimmingCharacters(in: .whitespacesAndNewlines) == profile.name {
                    self.draftName = ""
                }
                let place = openedDesktop ? "Desktop window" : "terminal"
                self.notice = Notice(
                    text: "Created \(profile.displayName). Sign in once in the new \(place). That login stays separate from Default.",
                    isError: false
                )
            }
        }
    }

    func delete(_ profile: Profile) {
        busy = true
        let paths = self.paths
        let display = profile.displayName
        Task {
            let error: String? = await Task.detached {
                do {
                    try ProfileDisk.delete(profile: profile, paths: paths)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            self.busy = false
            self.pendingDelete = nil
            if let error {
                self.notice = Notice(text: error, isError: true)
            } else {
                self.sessions.removeAll { $0.sourceProfile == profile.name }
                self.notice = Notice(text: "Removed \(display).", isError: false)
                self.refresh()
            }
        }
    }

    func relink(_ profile: Profile) {
        let paths = self.paths
        let directory = URL(fileURLWithPath: profile.configDir, isDirectory: true)
        Task {
            let result = await Task.detached {
                ProfileDisk.linkSharedFiles(into: directory, paths: paths)
            }.value
            let text: String
            if result.linked > 0 {
                text = "Linked \(result.linked) shared files from Default."
            } else if result.already > 0 {
                text = "Shared files are already linked."
            } else {
                text = "Default has no skills, settings, CLAUDE.md, or plugins to link yet."
            }
            self.notice = Notice(text: text, isError: false)
        }
    }

    func loadRecent() {
        let profiles = self.profiles
        guard !profiles.isEmpty else {
            sessions = []
            return
        }
        loadingSessions = sessions.isEmpty
        sessionGeneration += 1
        let generation = sessionGeneration
        let home = paths.home
        Task {
            let found = await Task.detached {
                Sessions.recent(across: profiles, limit: 12)
            }.value
            let mismatched = await Task.detached {
                Set(profiles.filter { profile in
                    guard let desktop = Sessions.desktopOrg(for: profile),
                          let terminal = Sessions.terminalOrg(for: profile, home: home) else { return false }
                    return desktop != terminal
                }.map(\.name))
            }.value
            guard generation == self.sessionGeneration else { return }
            self.sessions = found
            self.orgMismatch = mismatched
            self.loadingSessions = false
        }
    }

    var visibleSessions: [ClaudeSession] {
        let shown = showBtw ? sessions : sessions.filter { !$0.title.lowercased().hasPrefix("btw") }
        return Array(shown.prefix(6))
    }

    func continueElsewhere(_ session: ClaudeSession, on target: Profile) {
        guard claudeBinary != nil || claudeAppURL != nil else {
            notice = Notice(text: "Install Claude Desktop or the claude command before continuing a conversation.", isError: true)
            return
        }
        busy = true
        let kind = terminal
        let pathEnv = self.pathEnv
        let configDir: String? = target.isDefault ? nil : target.configDir
        let inDesktop = !continueInTerminal
        Task {
            let outcome: Outcome<Handoff> = await Task.detached {
                do {
                    return .success(try Sessions.handoff(session: session, to: target, inDesktop: inDesktop))
                } catch {
                    return .failure(error.localizedDescription)
                }
            }.value
            self.busy = false
            switch outcome {
            case .failure(let message):
                self.notice = Notice(text: message, isError: true)
            case .success(let handoff):
                let from = self.profiles.first { $0.name == session.sourceProfile }?.displayName ?? "the other account"
                let kept = handoff.keptTargetCopy
                    ? " Both accounts added messages since this conversation was copied, so \(target.displayName)’s own copy opened. The messages added on \(from) are still there."
                    : ""
                if self.continueInTerminal {
                    guard let binary = self.claudeBinary else {
                        self.notice = Notice(text: "The claude command is not installed. Switch Continue to Desktop in Settings.", isError: true)
                        return
                    }
                    do {
                        try Launcher.openTerminal(
                            kind: kind,
                            binary: binary,
                            configDir: configDir,
                            pathEnv: pathEnv,
                            workingDirectory: handoff.workingDirectory,
                            resumePath: handoff.resumePath
                        )
                    } catch {
                        self.notice = Notice(text: error.localizedDescription, isError: true)
                        return
                    }
                    self.notice = Notice(text: "Continuing on \(target.displayName) in Terminal. The next messages use that account’s limit." + kept, isError: false)
                    return
                }
                guard self.claudeAppURL != nil else {
                    self.notice = Notice(text: "Claude Desktop is not installed. Switch Continue to Terminal in Settings.", isError: true)
                    return
                }
                self.openInDesktop(session, on: target, note: kept)
            }
        }
    }

    /// Open the window if needed, then hand it a resume link. Desktop imports the conversation into
    /// its Code tab and shows it, or shows the entry it already has.
    private func openInDesktop(_ session: ClaudeSession, on target: Profile, note: String) {
        guard let link = URL(string: "claude://resume?session=\(session.id)") else { return }
        let dataDir = target.isDefault ? nil : target.desktopDataDir
        let wasOpen = !Launcher.desktopApps(dataDir: dataDir).isEmpty
        if !wasOpen {
            openDesktop(target)
        }
        notice = Notice(text: "Opening it in the \(target.displayName) window. The next messages use that account’s limit." + note, isError: false)
        Task {
            for _ in 0..<60 {
                if let app = Launcher.desktopApps(dataDir: dataDir).first {
                    // A window that just started needs a moment before it takes links.
                    if !wasOpen { try? await Task.sleep(nanoseconds: 5_000_000_000) }
                    ClaudeURLRelay.send(link, to: app.processIdentifier)
                    app.activate()
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            self.notice = Notice(text: "The \(target.displayName) window did not open, so the conversation could not be shown.", isError: true)
        }
    }

    func openDesktop(_ profile: Profile) {
        guard let app = claudeAppURL else {
            notice = Notice(text: BesideError.claudeAppMissing.localizedDescription, isError: true)
            return
        }
        guard !launching.contains(profile.id) else { return }
        launching.insert(profile.id)
        let binary = app.appendingPathComponent("Contents/MacOS/Claude").path
        let home = paths.home.path
        let pathEnv = self.pathEnv
        let configDir: String? = profile.isDefault ? nil : profile.configDir
        let dataDir: String? = profile.isDefault ? nil : profile.desktopDataDir
        let id = profile.id
        let others = isDesktopOpen(profile) ? [] : profiles
        let paths = self.paths
        let known = Set(ProfileDisk.loadState(paths).knownChats?[profile.name] ?? [])
        Task {
            let result = await Task.detached {
                others.isEmpty ? nil : Sessions.importSidebarCards(into: profile, from: others, known: known)
            }.value
            if let result {
                var state = ProfileDisk.loadState(paths)
                state.knownChats = (state.knownChats ?? [:]).merging([profile.name: result.known.sorted()]) { $1 }
                ProfileDisk.saveState(state, paths: paths)
            }
            let imported = result?.imported ?? 0
            if imported > 0 {
                self.notice = Notice(
                    text: "Added \(imported) conversations from your other Claude windows to \(profile.displayName)'s Code tab.",
                    isError: false
                )
            }
            let error: String? = await Task.detached {
                do {
                    try Launcher.openDesktop(
                        appBinary: binary,
                        home: home,
                        pathEnv: pathEnv,
                        configDir: configDir,
                        dataDir: dataDir
                    )
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            self.launching.remove(id)
            if let error {
                self.notice = Notice(text: error, isError: true)
            }
            self.refreshRunning()
        }
    }

    func quitDesktop(_ profile: Profile) {
        let asked = Launcher.quitDesktop(dataDir: profile.isDefault ? nil : profile.desktopDataDir)
        if asked == 0 {
            notice = Notice(text: "Could not find the \(profile.displayName) window to quit.", isError: true)
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.refreshRunning()
        }
    }

    func openTerminal(_ profile: Profile, subcommand: String? = nil) {
        guard let binary = claudeBinary else {
            notice = Notice(text: BesideError.claudeCLIMissing.localizedDescription, isError: true)
            return
        }
        let configDir: String? = profile.isDefault ? nil : profile.configDir
        do {
            try Launcher.openTerminal(
                kind: terminal,
                binary: binary,
                configDir: configDir,
                pathEnv: pathEnv,
                subcommand: subcommand
            )
            notice = nil
        } catch {
            notice = Notice(text: error.localizedDescription, isError: true)
        }
    }

    /// `claude setup-token` signs in through the browser and prints a long-lived token for headless use.
    /// The browser decides the account, so the notice names the one to pick. Beside never sees the token.
    func cloudToken(for profile: Profile) {
        openTerminal(profile, subcommand: "setup-token")
        guard notice == nil else { return }
        let who = auth[profile.name]?.email.map { " as \($0)" } ?? ""
        notice = Notice(
            text: "In the browser, sign in\(who) and approve. Terminal then prints a token: set it as CLAUDE_CODE_OAUTH_TOKEN in the cloud. It lasts a year, so keep it secret.",
            isError: false
        )
    }

    func copyCommand(for profile: Profile) {
        let text = Launcher.copyCommand(for: profile, binary: claudeBinary)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        notice = Notice(text: "Copied the launch command.", isError: false)
    }

    func reveal(_ profile: Profile) {
        let url = URL(fileURLWithPath: profile.configDir)
        guard FileManager.default.fileExists(atPath: url.path) else {
            notice = Notice(
                text: "That folder does not exist yet. Open the account once and Claude creates it.",
                isError: false
            )
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func setLoginItem(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemNote = nil
        } catch {
            loginItemNote = error.localizedDescription
        }
        let status = SMAppService.mainApp.status
        loginItemEnabled = status == .enabled
        if status == .requiresApproval {
            loginItemNote = "Approve Beside in System Settings → General → Login Items."
        }
    }

    private func refreshAuth() {
        authGeneration += 1
        let generation = authGeneration
        let jobs = profiles.map { profile in
            (profile.name, profile.isDefault ? nil : Optional(profile.configDir))
        }
        guard let binary = claudeBinary else {
            authPending = []
            return
        }
        let pathEnv = self.pathEnv
        authPending = Set(jobs.map(\.0))
        Task {
            for job in jobs {
                let snapshot = await Task.detached {
                    Launcher.authStatus(binary: binary, configDir: job.1, pathEnv: pathEnv)
                }.value
                guard generation == self.authGeneration else { return }
                self.auth[job.0] = snapshot
                self.authPending.remove(job.0)
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshRunning()
            }
        }
        self.timer = timer
    }
}
