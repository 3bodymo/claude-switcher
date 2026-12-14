// Renders the panel with made-up accounts into docs/, for the README. Run: scripts/screenshots.sh
import AppKit
import SwiftUI

@main
enum Screenshots {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("beside-demo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        makeDemo(home)
        let support = home.appendingPathComponent("Library/Application Support")
        let paths = Paths(home: home, appSupport: support.appendingPathComponent("Beside"), applicationSupportRoot: support)

        Task { @MainActor in
            let store = ProfileStore(paths: paths)
            while store.profiles.count < 3 || store.sessions.isEmpty || !store.authPending.isEmpty {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            store.auth = [
                "default": AuthSnapshot(email: "ada@example.com", plan: "max", org: nil, loggedIn: true, failed: false),
                "work": AuthSnapshot(email: "ada@acme.dev", plan: "team", org: "Acme", loggedIn: true, failed: false),
                "personal": AuthSnapshot(email: "ada.l@example.org", plan: "pro", org: nil, loggedIn: true, failed: false),
            ]
            store.running = [RunningInstance(dataDir: nil)]
            store.notice = nil
            for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                render(store, appearance: look, to: "docs/screenshot-\(name).png")
            }
            exit(0)
        }
        app.run()
    }

    @MainActor
    static func render(_ store: ProfileStore, appearance: NSAppearance.Name, to path: String) {
        let host = NSHostingView(rootView: PanelView(store: store))
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 400, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.setContentSize(host.fittingSize)
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        // The panel refreshes when it appears; hide that spinner so the header shows the refresh button.
        store.refreshing = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        window.orderOut(nil)
        print("Wrote \(path)")
    }

    static func makeDemo(_ home: URL) {
        let chats = [
            ("Fix the login redirect loop", "webapp", -600),
            ("Add dark mode to settings", "webapp", -5400),
            ("Write the 2.0 release notes", "docs", -86_400),
        ]
        for (index, chat) in chats.enumerated() {
            let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(TimeInterval(chat.2)))
            let lines = [
                #"{"type":"user","cwd":"/Users/ada/code/\#(chat.1)","timestamp":"\#(stamp)","message":{"content":"\#(chat.0)"}}"#,
                #"{"type":"ai-title","aiTitle":"\#(chat.0)"}"#,
            ]
            let config = index == 0 ? ".claude-work" : ".claude"
            write(lines.joined(separator: "\n"), home.appendingPathComponent("\(config)/projects/\(chat.1)/chat\(index).jsonl"))
        }
        for name in ["work", "personal"] {
            write(name + "\n", home.appendingPathComponent(".claude-\(name)/.profile-name"))
        }
    }

    static func write(_ text: String, _ url: URL) {
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: url, atomically: true, encoding: .utf8)
    }
}
