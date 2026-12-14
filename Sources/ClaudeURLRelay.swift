import AppKit
import CoreServices

/// A second Claude window is the same app, so macOS delivers the browser's `claude://` return to whichever window was already open. That window ignores a sign-in it did not start, and the new one stays on the Google sheet. Beside takes the link and hands it to every open Claude; only the window that started the sign-in accepts it.
enum ClaudeURLRelay {
    private static let claudeBundleID = "com.anthropic.claudefordesktop"
    private static let besideBundleID = "app.beside.mac"

    private static var claiming = false

    static func claim() {
        guard !claiming, Bundle.main.bundleIdentifier == besideBundleID, !ownsScheme() else { return }
        claiming = true
        let appURL = Bundle.main.bundleURL
        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "claude") { _ in
            LSSetDefaultHandlerForURLScheme("claude" as CFString, besideBundleID as CFString)
            claiming = false
        }
    }

    /// shortcut: a force quit skips this, so claude:// links open Beside until Claude itself is launched again and reclaims the scheme.
    static func restore() {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) else { return }
        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "claude") { _ in
            LSSetDefaultHandlerForURLScheme("claude" as CFString, claudeBundleID as CFString)
        }
    }

    private static func ownsScheme() -> Bool {
        guard let probe = URL(string: "claude://probe"),
              let current = NSWorkspace.shared.urlForApplication(toOpen: probe) else {
            return false
        }
        return Bundle(url: current)?.bundleIdentifier == besideBundleID
    }

    static func deliver(_ url: URL) {
        guard url.scheme?.caseInsensitiveCompare("claude") == .orderedSame else { return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID)
        let targets = recipients(for: url, among: apps)
        if targets.isEmpty {
            guard !Rules.isLoginCallback(url) else { return }
            openInClaude(url)
            return
        }
        for app in targets {
            send(url, to: app.processIdentifier)
        }
    }

    private static func recipients(for url: URL, among apps: [NSRunningApplication]) -> [NSRunningApplication] {
        if Rules.isLoginCallback(url) {
            return apps
        }
        if let active = apps.first(where: \.isActive) {
            return [active]
        }
        guard let oldest = apps.min(by: { ($0.launchDate ?? .distantFuture) < ($1.launchDate ?? .distantFuture) }) else {
            return []
        }
        return [oldest]
    }

    private static func openInClaude(_ url: URL) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeBundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config)
    }

    static func send(_ url: URL, to pid: pid_t) {
        let event = NSAppleEventDescriptor(
            eventClass: four("GURL"),
            eventID: four("GURL"),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setDescriptor(NSAppleEventDescriptor(string: url.absoluteString), forKeyword: four("----"))
        _ = try? event.sendEvent(options: [.noReply], timeout: 2)
    }

    private static func four(_ text: String) -> AEEventID {
        var value: UInt32 = 0
        for byte in text.utf8.prefix(4) {
            value = (value << 8) | UInt32(byte)
        }
        return AEEventID(value)
    }
}
