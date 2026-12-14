import Foundation

enum ProfileDisk {
    static func loadState(_ paths: Paths) -> AppState {
        guard let data = try? Data(contentsOf: paths.stateFile),
              let state = try? JSONDecoder().decode(AppState.self, from: data) else {
            return .empty
        }
        return state
    }

    static func saveState(_ state: AppState, paths: Paths) {
        do {
            try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths.appSupport.path)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: paths.stateFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.stateFile.path)
        } catch {
            return
        }
    }

    static func list(paths: Paths) -> [Profile] {
        var state = loadState(paths)
        var dirty = false
        var profiles = [
            Profile(
                name: "default",
                configDir: paths.defaultConfig.path,
                desktopDataDir: paths.stockClaudeDesktop.path,
                isDefault: true
            )
        ]

        let entries = (try? FileManager.default.contentsOfDirectory(
            at: paths.home,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsPackageDescendants]
        )) ?? []

        for entry in entries {
            let base = entry.lastPathComponent
            guard base.hasPrefix(".claude-") else { continue }
            let name = String(base.dropFirst(".claude-".count))
            guard Rules.isValidProfileName(name) else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                continue
            }
            let marker = entry.appendingPathComponent(".profile-name")
            guard FileManager.default.fileExists(atPath: marker.path) else { continue }
            let desktop = desktopDir(for: name, paths: paths, state: &state, dirty: &dirty)
            profiles.append(
                Profile(
                    name: name,
                    configDir: entry.path,
                    desktopDataDir: desktop,
                    isDefault: false
                )
            )
        }

        if dirty {
            saveState(state, paths: paths)
        }

        profiles.sort { lhs, rhs in
            if lhs.isDefault != rhs.isDefault {
                return lhs.isDefault
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return profiles
    }

    static func create(name rawName: String, paths: Paths) throws -> Profile {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            throw BesideError.emptyName
        }
        if name.lowercased() == "default" {
            throw BesideError.reservedName
        }
        if !Rules.isValidProfileName(name) {
            throw BesideError.invalidName
        }

        let directory = paths.configDir(for: name)
        let marker = directory.appendingPathComponent(".profile-name")
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory)
        if exists && FileManager.default.fileExists(atPath: marker.path) {
            throw BesideError.alreadyExists(name)
        }
        if exists {
            throw BesideError.notAProfile(name)
        }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try Data((name + "\n").utf8).write(to: marker, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        _ = linkSharedFiles(into: directory, paths: paths)
        installShortcuts(name: name, configPath: directory.path, paths: paths)

        var state = loadState(paths)
        var dirty = false
        let desktop = desktopDir(for: name, paths: paths, state: &state, dirty: &dirty)
        if dirty {
            saveState(state, paths: paths)
        }
        return Profile(name: name, configDir: directory.path, desktopDataDir: desktop, isDefault: false)
    }

    static func delete(profile: Profile, paths: Paths) throws {
        guard !profile.isDefault else { throw BesideError.deleteRefused }
        let config = URL(fileURLWithPath: profile.configDir)
        let expected = paths.configDir(for: profile.name).standardizedFileURL
        guard config.standardizedFileURL.path == expected.path else { throw BesideError.deleteRefused }
        let marker = config.appendingPathComponent(".profile-name")
        guard FileManager.default.fileExists(atPath: marker.path) else { throw BesideError.deleteRefused }
        try FileManager.default.removeItem(at: config)

        let desktop = URL(fileURLWithPath: profile.desktopDataDir).standardizedFileURL
        let ownedRoot = paths.desktopRoot.standardizedFileURL.path
        if desktop.deletingLastPathComponent().path == ownedRoot, desktop.lastPathComponent == profile.name {
            if FileManager.default.fileExists(atPath: desktop.path) {
                try FileManager.default.removeItem(at: desktop)
            }
        }

        removeShortcuts(name: profile.name, paths: paths)
        var state = loadState(paths)
        state.desktopDirs.removeValue(forKey: profile.name)
        state.knownChats?.removeValue(forKey: profile.name)
        saveState(state, paths: paths)
    }

    @discardableResult
    static func linkSharedFiles(into directory: URL, paths: Paths) -> LinkResult {
        var linked = 0
        var already = 0
        for item in Rules.sharedItems {
            let source = paths.defaultConfig.appendingPathComponent(item)
            guard fileExistsIncludingBrokenSymlink(source) else { continue }
            let destination = directory.appendingPathComponent(item)
            if fileExistsIncludingBrokenSymlink(destination) {
                already += 1
                continue
            }
            if (try? FileManager.default.createSymbolicLink(at: destination, withDestinationURL: source)) != nil {
                linked += 1
            }
        }
        return LinkResult(linked: linked, already: already)
    }

    private static func desktopDir(for name: String, paths: Paths, state: inout AppState, dirty: inout Bool) -> String {
        let ownedPrefix = paths.desktopRoot.standardizedFileURL.path + "/"
        if let saved = state.desktopDirs[name], saved.hasPrefix(ownedPrefix) {
            return saved
        }
        let url = paths.ownedDesktopDir(for: name)
        state.desktopDirs[name] = url.path
        dirty = true
        return url.path
    }

    private static func installShortcuts(name: String, configPath: String, paths: Paths) {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let fishConfig = paths.home.appendingPathComponent(".config/fish")
        let usesFish = shell.hasSuffix("/fish") || FileManager.default.fileExists(atPath: fishConfig.path)
        let usesZsh = shell.hasSuffix("/zsh")
            || FileManager.default.fileExists(atPath: paths.zshrc.path)
            || !usesFish
        if usesZsh {
            installZshAlias(name: name, configPath: configPath, paths: paths)
        }
        if usesFish {
            installFishFunction(name: name, configPath: configPath, paths: paths)
        }
    }

    private static func installZshAlias(name: String, configPath: String, paths: Paths) {
        let marker = "# Claude profile: \(name)"
        let value = "CLAUDE_CONFIG_DIR=\(Rules.shellSingleQuote(configPath)) claude"
        let alias = "alias claude-\(name)=\(Rules.shellSingleQuote(value))"
        var existing = (try? String(contentsOf: paths.zshrc, encoding: .utf8)) ?? ""
        if existing.contains("alias claude-\(name)=") {
            return
        }
        if !existing.isEmpty && !existing.hasSuffix("\n") {
            existing += "\n"
        }
        existing += "\n\(marker)\n\(alias)\n"
        try? Data(existing.utf8).write(to: paths.zshrc, options: .atomic)
    }

    private static func installFishFunction(name: String, configPath: String, paths: Paths) {
        let file = paths.fishFunctions.appendingPathComponent("claude-\(name).fish")
        if FileManager.default.fileExists(atPath: file.path) {
            return
        }
        let contents = """
        # Claude profile: \(name) (managed by Beside)
        function claude-\(name) --wraps claude --description 'Claude profile: \(name)'
            env CLAUDE_CONFIG_DIR=\(Rules.shellSingleQuote(configPath)) claude $argv
        end
        """
        try? FileManager.default.createDirectory(at: paths.fishFunctions, withIntermediateDirectories: true)
        try? Data(contents.utf8).write(to: file, options: .atomic)
    }

    private static func removeShortcuts(name: String, paths: Paths) {
        if var text = try? String(contentsOf: paths.zshrc, encoding: .utf8) {
            let marker = "# Claude profile: \(name)"
            let lines = text.components(separatedBy: "\n").filter { line in
                line != marker && !line.hasPrefix("alias claude-\(name)=")
            }
            text = lines.joined(separator: "\n")
            if !text.hasSuffix("\n") {
                text += "\n"
            }
            try? Data(text.utf8).write(to: paths.zshrc, options: .atomic)
        }

        let fish = paths.fishFunctions.appendingPathComponent("claude-\(name).fish")
        if let text = try? String(contentsOf: fish, encoding: .utf8),
           text.contains("managed by claude-switch") || text.contains("managed by Beside") {
            try? FileManager.default.removeItem(at: fish)
        }
    }

    private static func fileExistsIncludingBrokenSymlink(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) || isSymlink(url)
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }
}
