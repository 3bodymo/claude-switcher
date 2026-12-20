import Foundation

struct ClaudeSession: Identifiable, Equatable, Sendable {
    var id: String
    var transcript: String
    var slug: String
    var cwd: String?
    var title: String
    var modified: Date
    var sourceProfile: String

    var projectLabel: String {
        if let cwd, !cwd.isEmpty {
            return URL(fileURLWithPath: cwd).lastPathComponent
        }
        return slug
    }
}

struct Handoff: Sendable {
    var resumePath: String
    var workingDirectory: String?
    /// Both accounts added messages since the last copy, so the target kept its own version.
    var keptTargetCopy = false
}

enum Sessions {
    /// Newest first across accounts. Continue leaves copies of one conversation in several accounts, so each id
    /// appears once, from the account that wrote to it last.
    static func recent(across profiles: [Profile], limit: Int = 6) -> [ClaudeSession] {
        var newest: [String: ClaudeSession] = [:]
        for profile in profiles {
            for session in recent(in: profile, limit: limit) where (newest[session.id]?.modified ?? .distantPast) < session.modified {
                newest[session.id] = session
            }
        }
        return Array(newest.values.sorted { $0.modified > $1.modified }.prefix(limit))
    }

    static func recent(in profile: Profile, limit: Int = 6) -> [ClaudeSession] {
        let projects = URL(fileURLWithPath: profile.configDir, isDirectory: true)
            .appendingPathComponent("projects", isDirectory: true)
        guard let slugs = try? FileManager.default.contentsOfDirectory(
            at: projects,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var found: [(url: URL, modified: Date)] = []
        for slug in slugs {
            guard isDirectory(slug) else { continue }
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: slug,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for file in files where file.pathExtension == "jsonl" {
                guard !isSymlink(file) else { continue }
                let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                found.append((file, values?.contentModificationDate ?? .distantPast))
            }
        }

        // Claude adds bookkeeping lines to old transcripts (for example when a window starts), which moves the
        // file time but not the conversation. A file time is never earlier than its last message, so walk files
        // newest first and stop once a file time is older than every message time already picked.
        var picked: [(url: URL, modified: Date)] = []
        for item in found.sorted(by: { $0.modified > $1.modified }) {
            if picked.count >= limit, let oldest = picked.last, item.modified < oldest.modified {
                break
            }
            picked.append((item.url, tail(item.url).activity ?? item.modified))
            picked.sort { $0.modified > $1.modified }
            if picked.count > limit {
                picked.removeLast()
            }
        }

        return picked
            .map { item in
                let summary = summarize(item.url)
                let renamed = tail(item.url).title
                return ClaudeSession(
                    id: item.url.deletingPathExtension().lastPathComponent,
                    transcript: item.url.resolvingSymlinksInPath().path,
                    slug: item.url.deletingLastPathComponent().lastPathComponent,
                    cwd: summary.cwd,
                    title: renamed ?? summary.title ?? "Untitled conversation",
                    modified: item.modified,
                    sourceProfile: profile.name
                )
            }
    }

    /// Give the target account its own copy of the transcript. Desktop then opens it from a
    /// `claude://claude.ai/resume` link, and Terminal resumes it with `--resume`.
    static func handoff(session: ClaudeSession, to target: Profile, inDesktop: Bool = false) throws -> Handoff {
        let source = URL(fileURLWithPath: session.transcript)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw BesideError.launchFailed("That conversation file is no longer there.")
        }
        let destination = URL(fileURLWithPath: target.configDir, isDirectory: true)
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(session.slug, isDirectory: true)
            .appendingPathComponent(session.id + ".jsonl")
        let resolved = source.resolvingSymlinksInPath()
        var keptTargetCopy = FileManager.default.fileExists(atPath: destination.path) && !isSymlink(destination)
            && !extendsTranscript(resolved, older: destination)
            && !extendsTranscript(destination, older: resolved)
        // Set the target's copy aside (not deleted) and take the source when nothing real happened there:
        // Desktop adds its own setup lines on open, and a prompt stopped before any reply counts for nothing.
        // Deleting a chat in Desktop removes its Code tab entry but leaves the transcript, so that copy goes too.
        if keptTargetCopy && (!hasOwnReplies(destination, comparedTo: resolved)
            || inDesktop && !hasDesktopEntry(session.id, in: target)) {
            let aside = destination.appendingPathExtension("beside-deleted")
            try? FileManager.default.removeItem(at: aside)
            try FileManager.default.moveItem(at: destination, to: aside)
            keptTargetCopy = false
        }
        let resumePath = try placeTranscript(resolved, at: destination).path
        return Handoff(resumePath: resumePath, workingDirectory: session.cwd, keptTargetCopy: keptTargetCopy)
    }

    /// Give an account its own copy of a transcript. Claude Desktop refuses to open a transcript that is a link,
    /// so this always leaves a real file. An existing copy is replaced only when the source extends it, so no
    /// messages written on this account are lost.
    @discardableResult
    static func placeTranscript(_ source: URL, at destination: URL) throws -> URL {
        let manager = FileManager.default
        if isSymlink(destination) {
            try manager.removeItem(at: destination)
        } else if manager.fileExists(atPath: destination.path) {
            if destination.standardizedFileURL.path == source.standardizedFileURL.path {
                return destination
            }
            let sourceDate = (try? source.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let ownDate = (try? destination.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            guard sourceDate > ownDate, extendsTranscript(source, older: destination) else {
                return destination
            }
            let staged = destination.deletingLastPathComponent().appendingPathComponent(".beside-sync-\(UUID().uuidString)")
            try manager.copyItem(at: source, to: staged)
            _ = try manager.replaceItemAt(destination, withItemAt: staged)
            return destination
        }
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: source, to: destination)
        return destination
    }

    /// A transcript only ever grows, so the newer copy is safe to take only when it starts with every byte of the older one.
    static func extendsTranscript(_ newer: URL, older: URL) -> Bool {
        guard let old = try? Data(contentsOf: older),
              let handle = try? FileHandle(forReadingFrom: newer) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: old.count) else { return old.isEmpty }
        return head == old
    }

    /// Whether `copy` has a reply from Claude past the bytes it shares with `other`. Unreadable files count as yes.
    static func hasOwnReplies(_ copy: URL, comparedTo other: URL) -> Bool {
        guard let mine = try? Data(contentsOf: copy), let theirs = try? Data(contentsOf: other) else { return true }
        let limit = min(mine.count, theirs.count)
        var shared = 0
        mine.withUnsafeBytes { a in
            theirs.withUnsafeBytes { b in
                while shared < limit && a[shared] == b[shared] { shared += 1 }
            }
        }
        let lineStart = mine[..<shared].lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? 0
        return mine[lineStart...].split(separator: UInt8(ascii: "\n")).contains { line in
            let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
            return object?["type"] as? String == "assistant"
        }
    }

    /// The org Terminal bills to: the one saved with the account's command-line sign-in.
    static func terminalOrg(for profile: Profile, home: URL) -> String? {
        organizationUUID(configDir: profile.configDir, isDefault: profile.isDefault, home: home)
    }

    /// The org the account's Desktop window last switched to, from that window's own settings.
    static func desktopOrg(for profile: Profile) -> String? {
        guard let org = desktopConfig(profile)?["lastActiveOrgUuid"] as? String, !org.isEmpty else { return nil }
        return org
    }

    private static func desktopConfig(_ profile: Profile) -> [String: Any]? {
        let url = URL(fileURLWithPath: profile.desktopDataDir).appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Each Desktop window keeps its own Code tab list, per login and org. Copy in the entries other windows
    /// have for the logins and orgs this window already uses. A conversation file this account lacks is copied
    /// in from the account that has it, so the entry opens.
    ///
    /// `known` holds the entries this window had last time, as `account/org/id`. One that is known but gone was
    /// deleted in this window, so it stays out. Returns the entries to remember for next time.
    static func importSidebarCards(into target: Profile, from others: [Profile], known: Set<String>) -> (imported: Int, known: Set<String>) {
        let root = URL(fileURLWithPath: target.desktopDataDir, isDirectory: true)
            .appendingPathComponent("claude-code-sessions", isDirectory: true)
        let projects = URL(fileURLWithPath: target.configDir, isDirectory: true).appendingPathComponent("projects", isDirectory: true)
        var owned = transcripts(configDir: target.configDir)
        var imported = 0
        var seen: Set<String> = []
        for account in directories(in: root) {
            for org in directories(in: account) {
                let key = { (id: String) in "\(account.lastPathComponent)/\(org.lastPathComponent)/\(id)" }
                linkForeignScratch(cardsIn: org, target: target)
                var present = Set(cards(in: org).map(\.cliSessionId))
                defer { seen.formUnion(present.map(key)) }
                for other in others where !Rules.samePath(other.desktopDataDir, target.desktopDataDir) {
                    let source = URL(fileURLWithPath: other.desktopDataDir, isDirectory: true)
                        .appendingPathComponent("claude-code-sessions", isDirectory: true)
                        .appendingPathComponent(account.lastPathComponent, isDirectory: true)
                        .appendingPathComponent(org.lastPathComponent, isDirectory: true)
                    let found = cards(in: source).filter {
                        !present.contains($0.cliSessionId) && !known.contains(key($0.cliSessionId))
                    }
                    guard !found.isEmpty else { continue }
                    let theirs = transcripts(configDir: other.configDir)
                    for card in found {
                        let destination = org.appendingPathComponent(card.file.lastPathComponent)
                        guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
                        // Scratch chats work inside the other window's own storage, so they mean nothing here.
                        if card.cwd.contains("/scratch-workspaces/") { continue }
                        if owned[card.cliSessionId] == nil || isSymlink(owned[card.cliSessionId]!) {
                            guard let file = theirs[card.cliSessionId] else { continue }
                            let copy = projects
                                .appendingPathComponent(file.deletingLastPathComponent().lastPathComponent, isDirectory: true)
                                .appendingPathComponent(file.lastPathComponent)
                            guard let placed = try? placeTranscript(file.resolvingSymlinksInPath(), at: copy) else { continue }
                            owned[card.cliSessionId] = placed
                        }
                        if (try? FileManager.default.copyItem(at: card.file, to: destination)) != nil {
                            present.insert(card.cliSessionId)
                            imported += 1
                        }
                    }
                }
            }
        }
        return (imported, seen)
    }

    /// A no-folder chat continued from another window keeps that window's scratch folder, and Desktop lists a chat
    /// without a folder only when its folder is inside the window's own scratch area. So link the folder in there
    /// and point the entry at the link. The files stay where they are, shared by both windows.
    static func linkForeignScratch(cardsIn org: URL, target: Profile) {
        let manager = FileManager.default
        let scratchRoot = URL(fileURLWithPath: target.desktopDataDir, isDirectory: true)
            .appendingPathComponent("scratch-workspaces", isDirectory: true)
        let own = scratchRoot.standardizedFileURL.path + "/"
        let pattern = #"/scratch-workspaces/[^/]+/[^/]+/scratch-\d{4}-\d{2}-\d{2}-[0-9a-f]{6}$"#
        for card in cards(in: org) {
            guard let data = try? Data(contentsOf: card.file),
                  var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let origin = json["originCwd"] as? String, !origin.hasPrefix(own),
                  origin.range(of: pattern, options: .regularExpression) != nil,
                  manager.fileExists(atPath: origin) else { continue }
            let link = scratchRoot
                .appendingPathComponent(org.deletingLastPathComponent().lastPathComponent, isDirectory: true)
                .appendingPathComponent(org.lastPathComponent, isDirectory: true)
                .appendingPathComponent(URL(fileURLWithPath: origin).lastPathComponent)
            if let existing = try? manager.destinationOfSymbolicLink(atPath: link.path) {
                guard existing == origin else { continue }
            } else {
                guard !manager.fileExists(atPath: link.path),
                      (try? manager.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil,
                      (try? manager.createSymbolicLink(atPath: link.path, withDestinationPath: origin)) != nil else { continue }
            }
            for key in ["cwd", "originCwd"] {
                if let path = json[key] as? String, path == origin || path.hasPrefix(origin + "/") {
                    json[key] = link.path + path.dropFirst(origin.count)
                }
            }
            guard let updated = try? JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes]) else { continue }
            try? updated.write(to: card.file, options: .atomic)
        }
    }

    /// Whether any login and org in this account's Desktop window has a Code tab entry for the conversation.
    static func hasDesktopEntry(_ id: String, in profile: Profile) -> Bool {
        let root = URL(fileURLWithPath: profile.desktopDataDir, isDirectory: true)
            .appendingPathComponent("claude-code-sessions", isDirectory: true)
        return directories(in: root).contains { account in
            directories(in: account).contains { org in cards(in: org).contains { $0.cliSessionId == id } }
        }
    }

    private static func cards(in directory: URL) -> [(file: URL, cliSessionId: String, cwd: String)] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return files.compactMap { file in
            guard file.lastPathComponent.hasPrefix("local_"), file.pathExtension == "json", !isSymlink(file),
                  let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = json["cliSessionId"] as? String, !id.isEmpty else { return nil }
            return (file, id, (json["cwd"] as? String) ?? "")
        }
    }

    private static func transcripts(configDir: String) -> [String: URL] {
        let projects = URL(fileURLWithPath: configDir, isDirectory: true).appendingPathComponent("projects", isDirectory: true)
        var found: [String: URL] = [:]
        for slug in directories(in: projects) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: slug.path)) ?? []
            for name in names where name.hasSuffix(".jsonl") {
                found[String(name.dropLast(6))] = slug.appendingPathComponent(name)
            }
        }
        return found
    }

    private static func organizationUUID(configDir: String, isDefault: Bool, home: URL) -> String? {
        var candidates = [URL(fileURLWithPath: configDir).appendingPathComponent(".claude.json")]
        if isDefault {
            candidates.insert(home.appendingPathComponent(".claude.json"), at: 0)
        }
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            if let org = json["organizationUuid"] as? String, !org.isEmpty {
                return org
            }
            if let account = json["oauthAccount"] as? [String: Any],
               let org = account["organizationUuid"] as? String, !org.isEmpty {
                return org
            }
        }
        return nil
    }

    private static func summarize(_ file: URL) -> (title: String?, cwd: String?) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return (nil, nil) }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 262_144),
              let text = String(data: data, encoding: .utf8) else {
            return (nil, nil)
        }
        var cwd: String?
        var title: String?
        var userText: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).prefix(80) {
            guard let object = jsonObject(String(line)) else { continue }
            if cwd == nil, let found = object["cwd"] as? String, !found.isEmpty {
                cwd = found
            }
            if title == nil, let kind = object["type"] as? String, kind == "ai-title" || kind == "custom-title" {
                title = titleText(object)
            }
            if userText == nil, (object["type"] as? String) == "user" {
                userText = firstText(in: object)
            }
        }
        let chosen = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        // A first message often starts with pasted or system tags; keep only the words a person would recognise.
        let fallback = userText?
            .replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "`{3,}[a-zA-Z]*", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let usable = (chosen?.isEmpty == false ? chosen : nil) ?? (fallback?.isEmpty == false ? fallback : nil)
        return (usable.map { Rules.clip($0, limit: 80) }, cwd)
    }

    /// The newest message time and the newest title in a transcript, read from its last 256 KB.
    static func tail(_ file: URL) -> (activity: Date?, title: String?) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return (nil, nil) }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return (nil, nil) }
        try? handle.seek(toOffset: size > 262_144 ? size - 262_144 : 0)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return (nil, nil) }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        var activity: Date?
        var title: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).reversed() {
            guard let object = jsonObject(String(line)) else { continue }
            if activity == nil, let stamp = object["timestamp"] as? String {
                activity = precise.date(from: stamp) ?? plain.date(from: stamp)
            }
            if title == nil {
                title = titleText(object).map { Rules.clip($0, limit: 80) }
            }
            if activity != nil && title != nil { break }
        }
        return (activity, title)
    }

    /// Claude Code writes the name it gave a conversation as `aiTitle`, and a name the person gave it as `customTitle`.
    private static func titleText(_ object: [String: Any]) -> String? {
        guard let kind = object["type"] as? String, kind == "ai-title" || kind == "custom-title" else { return nil }
        let raw = (object["customTitle"] as? String) ?? (object["aiTitle"] as? String) ?? (object["title"] as? String)
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    private static func jsonObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func firstText(in value: Any, depth: Int = 0) -> String? {
        if depth > 6 { return nil }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 2 ? trimmed : nil
        }
        guard let dict = value as? [String: Any] else {
            if let array = value as? [Any] {
                for item in array {
                    if let found = firstText(in: item, depth: depth + 1) { return found }
                }
            }
            return nil
        }
        if let text = dict["text"] as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 2 { return trimmed }
        }
        if let content = dict["content"], let found = firstText(in: content, depth: depth + 1) {
            return found
        }
        if let message = dict["message"], let found = firstText(in: message, depth: depth + 1) {
            return found
        }
        return nil
    }

    private static func directories(in url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ))?.filter { isDirectory($0) } ?? []
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }
}
