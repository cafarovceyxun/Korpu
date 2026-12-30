import SwiftUI

@main
struct KorpuApp: App {
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup { RootView().environmentObject(session) }
    }
}

struct RootView: View {
    enum Page: String { case connect, servers, log, settings }

    @EnvironmentObject var session: Session
    @Environment(\.scenePhase) private var phase
    @State private var page = Page.connect
    @State private var importing: Import?

    var body: some View {
        TabView(selection: $page) {
            NavigationStack { ConnectView { importing = Import() } }
                .tabItem { Label("Bağlantı", systemImage: "point.bottomleft.forward.to.point.topright.scurvepath") }.tag(Page.connect)
            NavigationStack { ServersView(importing: $importing) }
                .tabItem { Label("Serverlər", systemImage: "server.rack") }.tag(Page.servers)
            NavigationStack { LogView() }
                .tabItem { Label("Jurnal", systemImage: "text.alignleft") }.tag(Page.log)
            NavigationStack { SettingsView() }
                .tabItem { Label("Ayarlar", systemImage: "gearshape") }.tag(Page.settings)
        }
        .sheet(item: $importing) { ImportSheet(text: $0.text) }
        .tint(.bridge)
        // Başqa tətbiqdə vless:// linkinə toxunanda: server yalnız istifadəçi təsdiqləyəndə əlavə olunur.
        .onOpenURL { importing = Import(text: $0.absoluteString) }
        .task(id: phase) { if phase == .active { await session.follow() } }
        #if DEBUG
        .onAppear {
            let a = ProcessInfo.processInfo.arguments
            if a.contains("-demo") { session.demo() }
            if let i = a.firstIndex(of: "-page"), i + 1 < a.count, let p = Page(rawValue: a[i + 1]) { page = p }
        }
        #endif
    }
}

struct Import: Identifiable { let id = UUID(); var text = "" }
