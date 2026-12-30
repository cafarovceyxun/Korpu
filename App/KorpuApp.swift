import SwiftUI

@main
enum Main {
    static func main() {
        guard CommandLine.arguments.contains("--check-service") else { return KorpuApp.main() }
        setlinebuf(stdout)
        Task { exit(await HelperRunner.check() ? 0 : 1) }
        RunLoop.main.run()
    }
}

struct KorpuApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var session = AppDelegate.session

    var body: some Scene {
        Window("Körpü", id: "main") { RootView().environmentObject(session) }
            .defaultSize(width: 860, height: 680)
            .commands {
                CommandMenu("VPN") {
                    Button(session.action) { session.toggle() }.keyboardShortcut("k").disabled(session.profiles.isEmpty)
                    Button("Serverləri yoxla") { session.probeAll() }.keyboardShortcut("t")
                }
            }
        MenuBarExtra { MenuPanel().environmentObject(session) } label: {
            Image(systemName: session.menuIcon).accessibilityLabel("Körpü: \(session.title)")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let session = Session()

    func applicationDidFinishLaunching(_ n: Notification) {
        if Self.session.settings.connectOnLaunch { Self.session.connect() }
    }
    /// Pəncərə bağlananda VPN menyu zolağında işləməyə davam edir.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard Self.session.isBusy else { return .terminateNow }
        Task { await Self.session.disconnect(); s.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
