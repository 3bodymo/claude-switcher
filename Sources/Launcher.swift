import AppKit
import Foundation

struct ResolvedTools: Sendable {
    var app: URL?
    var binary: String?
    var path: String?
}

enum Launcher {
    /// `open` drops `CLAUDE_CONFIG_DIR` on the way through launchd, so Desktop
    /// would silently come back as the default account. The binary is started
    /// directly, with the variable in that process's own environment.
    static func openDesktop(
        appBinary: String,
        home: String,
        pathEnv: String?,
        configDir: String?,
        dataDir: String?
    ) throws {
        guard FileManager.default.isExecutableFile(atPath: appBinary) else {
            throw BesideError.claudeAppMissing
        }
        if let dataDir {
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: dataDir, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        var environment = ProcessInfo.processInfo.environment
        if let pathEnv, !pathEnv.isEmpty {
            environment["PATH"] = pathEnv
        }
        environment["BESIDE_HOME"] = home
        environment["BESIDE_BINARY"] = appBinary
        if let configDir {
            environment["CLAUDE_CONFIG_DIR"] = configDir
        } else {
            environment.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        }

        let script: String
        if let dataDir {
            environment["BESIDE_DATA"] = dataDir
            script = """
            set -m || true
            binary="$BESIDE_BINARY"
            data="$BESIDE_DATA"
            home="$BESIDE_HOME"
            unset BESIDE_BINARY BESIDE_DATA BESIDE_HOME
            cd "$home" || exit 1
            nohup "$binary" --user-data-dir="$data" >/dev/null 2>&1 &
            disown || true
            """
        } else {
            script = """
            set -m || true
            binary="$BESIDE_BINARY"
            home="$BESIDE_HOME"
            unset BESIDE_BINARY BESIDE_HOME
            cd "$home" || exit 1
            nohup "$binary" >/dev/null 2>&1 &
            disown || true
            """
        }

        let result = Shell.run(
            executable: "/bin/bash",
            arguments: ["-c", script],
            environment: environment,
            timeout: 15
        )
        if result.timedOut || result.status != 0 {
            let detail = Rules.clip(result.output)
            throw BesideError.launchFailed(detail.isEmpty ? "Claude Desktop did not start." : detail)
        }
    }

    static func openTerminal(
        kind: TerminalKind,
        binary: String,
        configDir: String?,
        pathEnv: String?,
        workingDirectory: String? = nil,
        resumePath: String? = nil,
        subcommand: String? = nil
    ) throws {
        guard FileManager.default.isExecutableFile(atPath: binary) else {
            throw BesideError.claudeCLIMissing
        }
        let command = Rules.terminalCommand(
            binary: binary,
            configDir: configDir,
            workingDirectory: workingDirectory,
            resumePath: resumePath,
            subcommand: subcommand
        )
        switch kind {
        case .terminal:
            try runAppleScript("""
            tell application "Terminal"
              activate
              do script \(Rules.appleQuote(command))
            end tell
            """)
        case .iTerm:
            try runAppleScript("""
            tell application "iTerm"
              activate
              create window with default profile
              tell current session of current window
                write text \(Rules.appleQuote(command))
              end tell
            end tell
            """)
        case .ghostty:
            guard let ghostty = ghosttyBinary() else {
                throw BesideError.launchFailed("Ghostty is not installed.")
            }
            var environment = ProcessInfo.processInfo.environment
            if let pathEnv, !pathEnv.isEmpty {
                environment["PATH"] = pathEnv
            }
            environment["BESIDE_GHOSTTY"] = ghostty
            environment["BESIDE_CMD"] = command
            let script = """
            set -m || true
            ghostty="$BESIDE_GHOSTTY"
            cmd="$BESIDE_CMD"
            unset BESIDE_GHOSTTY BESIDE_CMD
            nohup "$ghostty" -e /bin/zsh -lc "$cmd" >/dev/null 2>&1 &
            disown || true
            """
            let result = Shell.run(
                executable: "/bin/bash",
                arguments: ["-c", script],
                environment: environment,
                timeout: 15
            )
            if result.timedOut || result.status != 0 {
                let detail = Rules.clip(result.output)
                throw BesideError.launchFailed(detail.isEmpty ? "Ghostty did not open." : detail)
            }
        }
    }

    static func authStatus(binary: String, configDir: String?, pathEnv: String?) -> AuthSnapshot {
        var environment = ProcessInfo.processInfo.environment
        if let pathEnv, !pathEnv.isEmpty {
            environment["PATH"] = pathEnv
        }
        if let configDir {
            environment["CLAUDE_CONFIG_DIR"] = configDir
        } else {
            environment.removeValue(forKey: "CLAUDE_CONFIG_DIR")
        }
        let result = Shell.run(
            executable: binary,
            arguments: ["auth", "status", "--json"],
            environment: environment,
            timeout: 25
        )
        if result.timedOut {
            return AuthSnapshot(email: nil, plan: nil, org: nil, loggedIn: false, failed: true)
        }
        return Rules.parseAuthStatus(result.output, status: result.status)
    }

    /// Ask one account's Desktop window to quit, as if the person pressed Command-Q in it.
    /// A nil data folder means the stock Claude window that Default uses.
    @MainActor
    static func quitDesktop(dataDir: String?) -> Int {
        desktopApps(dataDir: dataDir).filter { $0.terminate() }.count
    }

    /// The running Claude processes for one account's window. A nil data folder means the stock window.
    @MainActor
    static func desktopApps(dataDir: String?) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard app.executableURL?.path.hasSuffix("/Contents/MacOS/Claude") == true else { return false }
            let command = Shell.run(
                executable: "/bin/ps",
                arguments: ["-o", "command=", "-p", String(app.processIdentifier)],
                timeout: 5
            ).output
            let found = Rules.userDataDir(in: command)
            if let dataDir {
                return found.map { Rules.samePath($0, dataDir) } ?? false
            }
            return found == nil
        }
    }

    static func runningInstances() -> [RunningInstance] {
        let result = Shell.run(executable: "/bin/ps", arguments: ["-axo", "command="], timeout: 8)
        return Rules.runningInstances(from: result.output)
    }

    static func resolveTools(home: URL) -> ResolvedTools {
        let probed = probeLoginShell()
        var binary = probed.binary
        if binary == nil || !FileManager.default.isExecutableFile(atPath: binary ?? "") {
            binary = fallbackBinary(home: home)
        }
        let app = findClaudeApp(home: home)
        return ResolvedTools(app: app, binary: binary, path: probed.path)
    }

    static func availableTerminals() -> [TerminalKind] {
        var kinds: [TerminalKind] = [.terminal]
        if appExists("iTerm.app") {
            kinds.append(.iTerm)
        }
        if ghosttyBinary() != nil {
            kinds.append(.ghostty)
        }
        return kinds
    }

    static func ghosttyBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/Applications/Ghostty.app/Contents/MacOS/ghostty",
            home + "/Applications/Ghostty.app/Contents/MacOS/ghostty",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func copyCommand(for profile: Profile, binary: String?) -> String {
        let config = profile.isDefault ? nil : profile.configDir
        let cli = binary ?? "claude"
        var lines = [
            "# Terminal",
            Rules.terminalCommand(binary: cli, configDir: config),
            "",
            "# Claude Desktop, including the Code tab",
        ]
        if profile.isDefault {
            lines.append("unset CLAUDE_CONFIG_DIR; exec /Applications/Claude.app/Contents/MacOS/Claude")
        } else {
            lines.append(
                "CLAUDE_CONFIG_DIR=\(Rules.shellSingleQuote(profile.configDir)) /Applications/Claude.app/Contents/MacOS/Claude --user-data-dir=\(Rules.shellSingleQuote(profile.desktopDataDir))"
            )
        }
        return lines.joined(separator: "\n")
    }

    private static func runAppleScript(_ source: String) throws {
        let result = Shell.run(executable: "/usr/bin/osascript", arguments: ["-e", source], timeout: 20)
        if result.timedOut || result.status != 0 {
            let detail = Rules.clip(result.output)
            throw BesideError.launchFailed(detail.isEmpty ? "The terminal did not open." : detail)
        }
    }

    private static func probeLoginShell() -> (path: String?, binary: String?) {
        let script = #"print -r -- "BESIDE-PATH:$PATH"; bin=$(command -v claude || true); print -r -- "BESIDE-BIN:$bin""#
        let result = Shell.run(executable: "/bin/zsh", arguments: ["-lic", script], timeout: 20)
        var path: String?
        var binary: String?
        for lineSub in result.output.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(lineSub)
            if line.hasPrefix("BESIDE-PATH:") {
                path = String(line.dropFirst("BESIDE-PATH:".count))
            } else if line.hasPrefix("BESIDE-BIN:") {
                let value = String(line.dropFirst("BESIDE-BIN:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if value.hasPrefix("/") {
                    binary = value
                }
            }
        }
        return (path, binary)
    }

    private static func fallbackBinary(home: URL) -> String? {
        let candidates = [
            home.appendingPathComponent(".local/bin/claude").path,
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func findClaudeApp(home: URL) -> URL? {
        let directories = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
        ]
        for directory in directories {
            let app = directory.appendingPathComponent("Claude.app", isDirectory: true)
            let binary = app.appendingPathComponent("Contents/MacOS/Claude")
            if FileManager.default.isExecutableFile(atPath: binary.path) {
                return app
            }
        }
        return nil
    }

    private static func appExists(_ name: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.fileExists(atPath: "/Applications/\(name)")
            || FileManager.default.fileExists(atPath: home + "/Applications/\(name)")
    }
}
