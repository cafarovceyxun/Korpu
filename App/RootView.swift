import SwiftUI

struct RootView: View {
    enum Page: String, CaseIterable, Identifiable {
        case connect, servers, log, settings
        var id: String { rawValue }
        var title: String { ["connect": "Bağlantı", "servers": "Serverlər", "log": "Jurnal", "settings": "Ayarlar"][rawValue]! }
        var icon: String { ["connect": "point.bottomleft.forward.to.point.topright.scurvepath", "servers": "server.rack", "log": "text.alignleft", "settings": "gearshape"][rawValue]! }
    }

    @EnvironmentObject var session: Session
    @State var page: Page? = .connect
    @State private var importing = false

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { Label($0.title, systemImage: $0.icon).tag($0) }
                .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            Group {
                switch page ?? .connect {
                case .connect: ConnectView { importing = true }
                case .servers: ServersView(importing: $importing)
                case .log: LogView()
                case .settings: SettingsView()
                }
            }
            .navigationTitle((page ?? .connect).title)
        }
        .tint(.bridge)
        .frame(minWidth: 780, minHeight: 600)
        .sheet(isPresented: $importing) { ImportSheet() }
    }
}

struct MenuPanel: View {
    @EnvironmentObject var session: Session
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).font(.title3.weight(.semibold))
                    Text(session.active.map { "\($0.name) · \(session.latency ?? 0) ms" } ?? "Körpü").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(session.action) { session.toggle() }.buttonStyle(.borderedProminent)
                    .tint(session.state == .off ? .bridge : .gray)
                    .disabled(session.profiles.isEmpty || session.state == .stopping)
            }
            if session.state == .on {
                HStack {
                    Label(Fmt.speed(session.samples.last?.down ?? 0), systemImage: "arrow.down").foregroundStyle(Color.bridge)
                    Spacer()
                    Label(Fmt.speed(session.samples.last?.up ?? 0), systemImage: "arrow.up").foregroundStyle(Color.upload)
                }
                .font(.callout).monospacedDigit()
            }
            if let m = session.message { Text(m).font(.callout).foregroundStyle(Color.upload).fixedSize(horizontal: false, vertical: true) }
            if session.profiles.count > 1 {
                Picker("Server", selection: $session.selected) { ForEach(session.profiles) { Text($0.name).tag(Optional($0.id)) } }
                    .disabled(session.isBusy)
            }
            Divider()
            HStack {
                Button("Pəncərəni aç") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                Spacer()
                Button("Çıx") { NSApp.terminate(nil) }
            }
        }
        .padding(14).frame(width: 290)
    }
}
