import AppKit
import SwiftUI

final class BesideDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            ClaudeURLRelay.deliver(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ClaudeURLRelay.restore()
    }
}

@main
struct BesideApp: App {
    @NSApplicationDelegateAdaptor(BesideDelegate.self) var delegate
    @StateObject private var store = ProfileStore()

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(store: store)
        } label: {
            Image(nsImage: Logo.menuBar(filled: store.anyDesktopOpen))
                .accessibilityLabel("Beside")
        }
        .menuBarExtraStyle(.window)
    }
}
