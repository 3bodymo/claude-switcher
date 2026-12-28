// Renders the README picture into docs/: the real panel, between two drawn Claude windows, with
// made-up accounts and chats. Run: scripts/screenshots.sh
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
            store.running = [RunningInstance(dataDir: nil), RunningInstance(dataDir: store.profiles.first { $0.name == "personal" }!.desktopDataDir)]
            store.notice = nil
            for scheme in [ColorScheme.light, .dark] {
                let panel = renderPanel(store, appearance: scheme == .dark ? .darkAqua : .aqua)
                let renderer = ImageRenderer(content: Scene(panel: panel).environment(\.colorScheme, scheme))
                renderer.scale = 2
                let path = "docs/continue-\(scheme == .dark ? "dark" : "light").png"
                // Redrawn into a plain 8-bit bitmap, the PNG is about a quarter of the size.
                let image = renderer.cgImage!
                let flat = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                flat.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                let rep = NSBitmapImageRep(cgImage: flat.makeImage()!)
                try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
                print("Wrote \(path)")
            }
            exit(0)
        }
        app.run()
    }

    @MainActor
    static func renderPanel(_ store: ProfileStore, appearance: NSAppearance.Name) -> NSImage {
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
        window.orderOut(nil)
        let image = NSImage(size: host.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    static let chats = [
        ("Fix the login redirect loop", "webapp", -600),
        ("Add dark mode to settings", "webapp", -5400),
        ("Write the 2.0 release notes", "docs", -86_400),
    ]

    static func makeDemo(_ home: URL) {
        for (index, chat) in chats.enumerated() {
            let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(TimeInterval(chat.2)))
            let lines = [
                #"{"type":"user","cwd":"/Users/ada/code/\#(chat.1)","timestamp":"\#(stamp)","message":{"content":"\#(chat.0)"}}"#,
                #"{"type":"ai-title","aiTitle":"\#(chat.0)"}"#,
            ]
            write(lines.joined(separator: "\n"), home.appendingPathComponent(".claude/projects/\(chat.1)/chat\(index).jsonl"))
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

/// Default hits its limit, the panel continues the chat, and the personal window picks it up.
private struct Scene: View {
    @Environment(\.colorScheme) private var scheme
    let panel: NSImage

    var body: some View {
        let dark = scheme == .dark
        ZStack(alignment: .topLeading) {
            dark ? Color(hex: 0x3B2A20) : Color(hex: 0xE6CFBF)
            ClaudeWindow(account: "Default", plan: "Max", limited: true)
                .frame(width: 350, height: panel.size.height)
                .offset(x: 18, y: 26)
            Image(nsImage: panel)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.18)))
                .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
                .offset(x: 444, y: 26)
            Image(nsImage: NSCursor.arrow.image)
                .offset(x: 722, y: 196)
            ClaudeWindow(account: "personal", plan: "Pro", limited: false)
                .frame(width: 350, height: panel.size.height)
                .offset(x: 920, y: 26)
            ForEach([378.0, 854.0], id: \.self) { x in
                arrow.offset(x: x, y: 180).foregroundStyle(dark ? Color(hex: 0xE39A6E) : Color(hex: 0xA04E24))
            }
        }
        .frame(width: 1288, height: panel.size.height + 56)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// A slightly arched line with a solid tip, 56 points wide.
    private var arrow: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: 2, y: 20))
                path.addQuadCurve(to: CGPoint(x: 43, y: 15), control: CGPoint(x: 22, y: 6))
            }
            .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round))
            let tip = Path { path in
                path.move(to: CGPoint(x: 54, y: 20))
                path.addLine(to: CGPoint(x: 39, y: 22))
                path.addLine(to: CGPoint(x: 46, y: 8.5))
                path.closeSubpath()
            }
            tip.fill()
            tip.stroke(style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }
        .frame(width: 56, height: 28)
    }
}

private struct ClaudeWindow: View {
    @Environment(\.colorScheme) private var scheme
    let account: String
    let plan: String
    let limited: Bool

    private var dark: Bool { scheme == .dark }
    private var soft: Color { Color.primary.opacity(dark ? 0.1 : 0.06) }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Divider()
            chat
        }
        .font(.system(size: 14))
        .background(dark ? Color(hex: 0x262624) : .white)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.18)))
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 14, y: 7)
    }

    private var titleBar: some View {
        HStack(spacing: 8) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 12, height: 12) }
            Image(systemName: "sidebar.left").foregroundStyle(.secondary).padding(.leading, 8)
            Spacer()
            Text(account).fontWeight(.semibold)
            Text(plan).foregroundStyle(.secondary)
            Text("A").font(.system(size: 12, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(soft, in: Circle())
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(dark ? Color(hex: 0x1F1E1D) : Color(hex: 0xF6F5F0))
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Text(Screenshots.chats[0].0).fontWeight(.semibold)
                Text(Screenshots.chats[0].1).foregroundStyle(.secondary)
            }
            .padding(.bottom, 4)
            ask("Signing in sends me back to the login page.")
            Text("The session cookie is set after the redirect. I’ll set it first.")
                .fixedSize(horizontal: false, vertical: true)
            edit("Edited", "auth/session.ts", "+6", "−2")
            if !limited {
                ask("Keep going, and add a test.")
                edit("Created", "auth/session.test.ts", "+24", nil)
                Text("Done. Signing in now lands on the dashboard.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if limited {
                Label("You’ve hit your limit. It resets at 5 PM.", systemImage: "exclamationmark.circle")
                    .fontWeight(.medium)
                    .foregroundStyle(dark ? Color(hex: 0xF2C078) : Color(hex: 0x7A4A00))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack {
                Text("Reply…").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Color(hex: 0xC6613F).opacity(limited ? 0.45 : 1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .padding(.leading, 12)
            .padding(8)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.18)))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ask(_ text: String) -> some View {
        Text(text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func edit(_ verb: String, _ file: String, _ added: String, _ removed: String?) -> some View {
        HStack(spacing: 6) {
            Text(verb).foregroundStyle(.secondary)
            Text(file).font(.system(size: 12, design: .monospaced))
            Text(added).foregroundStyle(dark ? Color(hex: 0x7CC47F) : Color(hex: 0x2B7A35))
            if let removed {
                Text(removed).foregroundStyle(dark ? Color(hex: 0xF08A80) : Color(hex: 0xB3372C))
            }
        }
    }
}

private extension Color {
    init(hex: Int) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
