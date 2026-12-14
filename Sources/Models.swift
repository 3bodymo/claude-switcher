import Foundation

struct Paths: Sendable {
    var home: URL
    var appSupport: URL
    var applicationSupportRoot: URL

    static func live() -> Paths {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return Paths(
            home: home,
            appSupport: root.appendingPathComponent("Beside", isDirectory: true),
            applicationSupportRoot: root
        )
    }

    var defaultConfig: URL {
        home.appendingPathComponent(".claude", isDirectory: true)
    }

    var stockClaudeDesktop: URL {
        applicationSupportRoot.appendingPathComponent("Claude", isDirectory: true)
    }

    func configDir(for name: String) -> URL {
        if name == "default" {
            return defaultConfig
        }
        return home.appendingPathComponent(".claude-\(name)", isDirectory: true)
    }

    var desktopRoot: URL {
        appSupport.appendingPathComponent("desktop", isDirectory: true)
    }

    func ownedDesktopDir(for name: String) -> URL {
        desktopRoot.appendingPathComponent(name, isDirectory: true)
    }

    var stateFile: URL {
        appSupport.appendingPathComponent("state.json")
    }

    var zshrc: URL {
        home.appendingPathComponent(".zshrc")
    }

    var fishFunctions: URL {
        home.appendingPathComponent(".config/fish/functions", isDirectory: true)
    }
}

struct Profile: Identifiable, Equatable, Sendable {
    var name: String
    var configDir: String
    var desktopDataDir: String
    var isDefault: Bool

    var id: String { name }

    var displayName: String {
        isDefault ? "Default" : name
    }
}

struct AuthSnapshot: Equatable, Sendable {
    var email: String?
    var plan: String?
    var org: String?
    var loggedIn: Bool
    var failed: Bool

    static let unread = AuthSnapshot(email: nil, plan: nil, org: nil, loggedIn: false, failed: false)
}

struct RunningInstance: Equatable, Sendable {
    /// Nil means a Claude Desktop process launched without `--user-data-dir`, which is the stock account.
    var dataDir: String?
}

enum TerminalKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case terminal
    case iTerm
    case ghostty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .terminal: return "Terminal"
        case .iTerm: return "iTerm"
        case .ghostty: return "Ghostty"
        }
    }
}

struct AppState: Codable, Sendable {
    var terminal: String
    var desktopDirs: [String: String]
    /// Nil in files saved before the switch existed, which means off.
    var showBtw: Bool? = nil
    /// Nil in older files, which means Desktop.
    var continueInTerminal: Bool? = nil
    /// Per profile, the Code tab entries its Desktop window had when Beside last opened it, so ones
    /// deleted since are not added back from other windows.
    var knownChats: [String: [String]]? = nil

    static let empty = AppState(terminal: TerminalKind.terminal.rawValue, desktopDirs: [:])
}

struct Notice: Equatable, Sendable {
    var text: String
    var isError: Bool
}

struct LinkResult: Sendable {
    var linked: Int
    var already: Int
}

enum BesideError: LocalizedError, Sendable {
    case emptyName
    case invalidName
    case reservedName
    case alreadyExists(String)
    case notAProfile(String)
    case claudeAppMissing
    case claudeCLIMissing
    case launchFailed(String)
    case deleteRefused

    var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Type a name first. Work and personal are the usual ones."
        case .invalidName:
            return "Start with a letter. Then use letters, numbers, hyphens, or underscores, up to 32 characters."
        case .reservedName:
            return "Default is the account already stored in ~/.claude."
        case .alreadyExists(let name):
            return "A profile named \(name) is already there."
        case .notAProfile(let name):
            return "The folder ~/.claude-\(name) is already there, and it is not a profile. Pick another name, or move that folder aside."
        case .claudeAppMissing:
            return "Claude Desktop is not installed in /Applications or in your home Applications folder."
        case .claudeCLIMissing:
            return "The claude command is not installed, so Terminal cannot open this account."
        case .launchFailed(let detail):
            return detail
        case .deleteRefused:
            return "Beside will not delete that folder."
        }
    }
}
