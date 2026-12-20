// Checks for the rules and file handling Beside relies on, run against the real sources. Run: tests/run.sh
import Foundation

@main
enum Checks {
    static let manager = FileManager.default
    static var failures = 0

    static func check(_ ok: Bool, _ what: String, line: Int = #line) {
        if !ok {
            failures += 1
            print("FAIL line \(line): \(what)")
        }
    }

    static func write(_ text: String, _ url: URL) {
        try! manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func read(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func profile(_ root: URL, _ name: String) -> Profile {
        Profile(
            name: name,
            configDir: root.appendingPathComponent("\(name)-config").path,
            desktopDataDir: root.appendingPathComponent("\(name)-desktop").path,
            isDefault: false
        )
    }

    static func transcript(_ p: Profile, _ id: String = "abc") -> URL {
        URL(fileURLWithPath: p.configDir).appendingPathComponent("projects/app/\(id).jsonl")
    }

    static func card(_ p: Profile, _ id: String) -> URL {
        URL(fileURLWithPath: p.desktopDataDir).appendingPathComponent("claude-code-sessions/acct/org/local_\(id).json")
    }

    static func session(from p: Profile) -> ClaudeSession {
        ClaudeSession(id: "abc", transcript: transcript(p).path, slug: "app", cwd: nil, title: "t", modified: Date(), sourceProfile: p.name)
    }

    static func main() throws {
        rules()
        let root = manager.temporaryDirectory.appendingPathComponent("beside-checks-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        try transcripts(root)
        try handoff(root)
        if failures > 0 {
            print("\(failures) checks failed")
            exit(1)
        }
        print("All checks passed")
    }

    static func rules() {
        for name in ["work", "Personal_2", String(repeating: "a", count: 32)] {
            check(Rules.isValidProfileName(name), "\(name) is a valid profile name")
        }
        for name in ["default", "Default", "", "1work", String(repeating: "a", count: 33), "work.2", "work name"] {
            check(!Rules.isValidProfileName(name), "\(name) is not a valid profile name")
        }

        check(Rules.shellSingleQuote("it's") == "'it'\\''s'", "single quotes are escaped")
        let command = Rules.terminalCommand(
            binary: "/Users/ada/.local/bin/claude",
            configDir: "/Users/ada/.claude-work",
            workingDirectory: "/Users/ada/it's a project",
            resumePath: "/Users/ada/.claude/projects/app/abc.jsonl"
        )
        check(command.contains("cd '/Users/ada/it'\\''s a project'"), "command changes to the project folder")
        check(command.contains("export CLAUDE_CONFIG_DIR='/Users/ada/.claude-work'"), "command picks the account")
        check(command.contains("--resume '/Users/ada/.claude/projects/app/abc.jsonl'"), "command resumes the transcript")
        let token = Rules.terminalCommand(binary: "/usr/local/bin/claude", configDir: "/Users/ada/.claude-work", subcommand: "setup-token")
        check(token.hasSuffix("exec '/usr/local/bin/claude' setup-token") && token.contains("CLAUDE_CONFIG_DIR='/Users/ada/.claude-work'"), "cloud token runs setup-token on the account")
        let plain = Rules.terminalCommand(binary: "/usr/local/bin/claude", configDir: nil)
        check(plain.hasPrefix("unset CLAUDE_CONFIG_DIR") && !plain.contains("CLAUDE_CONFIG_DIR="), "Default clears the variable")

        for link in ["claude://claude.ai/login/app-google-auth?code=abc", "claude://claude.ai/magic-link", "claude://claude.ai/sso-callback"] {
            check(Rules.isLoginCallback(URL(string: link)!), "\(link) is a sign-in return")
        }
        for link in ["claude://claude.ai/chat/123", "https://claude.ai/login/app-google-auth"] {
            check(!Rules.isLoginCallback(URL(string: link)!), "\(link) is not a sign-in return")
        }

        let ps = """
        /Applications/Claude.app/Contents/MacOS/Claude
        /Applications/Claude.app/Contents/MacOS/Claude --user-data-dir=/Users/ada/Library/Application Support/Beside/desktop/work
        /Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper --type=gpu --user-data-dir=/Users/ada/Library/Application Support/Claude
        """
        check(
            Rules.runningInstances(from: ps) == [RunningInstance(dataDir: nil), RunningInstance(dataDir: "/Users/ada/Library/Application Support/Beside/desktop/work")],
            "only main Desktop processes count, with their data folder"
        )
    }

    static func transcripts(_ root: URL) throws {
        let p = profile(root, "summary")
        write("""
        {"type":"user","cwd":"/Users/ada/beside","message":{"content":[{"type":"text","text":"first prompt"}]}}
        {"type":"ai-title","aiTitle":"Fix the login redirect"}
        """, transcript(p, "titled"))
        write(#"{"type":"user","cwd":"/tmp/app","message":{"content":"<b>Ship</b> the menu bar"}}"#, transcript(p, "untitled"))
        let found = Dictionary(uniqueKeysWithValues: Sessions.recent(in: p).map { ($0.id, $0) })
        check(found["titled"]?.title == "Fix the login redirect" && found["titled"]?.cwd == "/Users/ada/beside", "title comes from ai-title")
        check(found["untitled"]?.title == "Ship the menu bar", "untitled conversation falls back to the first message, without tags")
    }

    static func handoff(_ root: URL) throws {
        let a = profile(root, "a")
        let b = profile(root, "b")

        // A to B, more work on B, then back to A: A takes B's longer copy.
        write("one\n", transcript(a))
        var handoff = try Sessions.handoff(session: session(from: a), to: b)
        check(!handoff.keptTargetCopy && read(transcript(b)) == "one\n", "first handoff copies the transcript")
        Thread.sleep(forTimeInterval: 0.05)
        write("one\ntwo\n", transcript(b))
        handoff = try Sessions.handoff(session: session(from: b), to: a)
        check(!handoff.keptTargetCopy && read(transcript(a)) == "one\ntwo\n", "round trip brings B's messages back")

        // Both sides add replies: A keeps its own copy, and the handoff says so.
        let fromA = "one\ntwo\n" + #"{"type":"assistant","text":"from-a"}"# + "\n"
        let fromB = "one\ntwo\n" + #"{"type":"assistant","text":"from-b"}"# + "\n"
        write(fromA, transcript(a))
        Thread.sleep(forTimeInterval: 0.05)
        write(fromB, transcript(b))
        handoff = try Sessions.handoff(session: session(from: b), to: a)
        check(handoff.keptTargetCopy && read(transcript(a)) == fromA, "diverged copies keep A's messages and are reported")

        // Same in Desktop while A's window still lists the chat: A's copy stays.
        write(#"{"cliSessionId":"abc"}"#, card(a, "x"))
        handoff = try Sessions.handoff(session: session(from: b), to: a, inDesktop: true)
        check(handoff.keptTargetCopy && read(transcript(a)) == fromA, "a listed chat keeps its own copy")

        // The chat was deleted in A's window: B's copy wins, and A's old copy is set aside.
        try manager.removeItem(at: card(a, "x"))
        handoff = try Sessions.handoff(session: session(from: b), to: a, inDesktop: true)
        check(!handoff.keptTargetCopy && read(transcript(a)) == fromB, "a chat deleted in Desktop takes the newer copy")
        check(read(transcript(a).appendingPathExtension("beside-deleted")) == fromA, "the deleted chat's copy is kept aside")

        // A only got Desktop's setup lines and a prompt stopped before any reply: B's copy wins, even listed.
        let stopped = "one\ntwo\n" + #"{"type":"custom-title"}"# + "\n" + #"{"type":"user","text":"continue"}"# + "\n"
        write(stopped, transcript(a))
        write(#"{"cliSessionId":"abc"}"#, card(a, "x"))
        handoff = try Sessions.handoff(session: session(from: b), to: a, inDesktop: true)
        check(!handoff.keptTargetCopy && read(transcript(a)) == fromB, "a copy with no replies of its own takes the newer copy")
        try manager.removeItem(at: card(a, "x"))

        // B's window has chat abc and A's window uses the same login and org: the first open of A imports it.
        write(#"{"cliSessionId":"abc","cwd":"/tmp/app"}"#, card(b, "1"))
        try manager.createDirectory(at: card(a, "1").deletingLastPathComponent(), withIntermediateDirectories: true)
        var result = Sessions.importSidebarCards(into: a, from: [b], known: [])
        check(result.imported == 1 && manager.fileExists(atPath: card(a, "1").path) && result.known == ["acct/org/abc"], "Code tab entry is imported and remembered")

        // Deleted in A's window: the next open leaves it deleted.
        try manager.removeItem(at: card(a, "1"))
        result = Sessions.importSidebarCards(into: a, from: [b], known: result.known)
        check(result.imported == 0 && !manager.fileExists(atPath: card(a, "1").path), "a deleted chat does not come back")

        // A no-folder chat continued from B's window: A links B's scratch folder into its own scratch area.
        let foreign = URL(fileURLWithPath: b.desktopDataDir).appendingPathComponent("scratch-workspaces/acct/org/scratch-2026-12-07-587b11")
        try manager.createDirectory(at: foreign, withIntermediateDirectories: true)
        write(#"{"cliSessionId":"s","cwd":"\#(foreign.path)","originCwd":"\#(foreign.path)","title":"t"}"#, card(a, "s"))
        Sessions.linkForeignScratch(cardsIn: card(a, "s").deletingLastPathComponent(), target: a)
        let link = URL(fileURLWithPath: a.desktopDataDir).appendingPathComponent("scratch-workspaces/acct/org/scratch-2026-12-07-587b11").path
        let fixed = (try? JSONSerialization.jsonObject(with: Data(contentsOf: card(a, "s")))) as? [String: Any]
        check(fixed?["cwd"] as? String == link && fixed?["originCwd"] as? String == link && fixed?["title"] as? String == "t", "the entry points at A's own scratch area")
        check((try? manager.destinationOfSymbolicLink(atPath: link)) == foreign.path, "the link leads to B's folder")
        Sessions.linkForeignScratch(cardsIn: card(a, "s").deletingLastPathComponent(), target: a)
        check((try? manager.destinationOfSymbolicLink(atPath: link)) == foreign.path, "a second pass changes nothing")
    }
}
