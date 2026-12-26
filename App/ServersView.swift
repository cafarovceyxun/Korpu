import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

struct ServersView: View {
    @EnvironmentObject var session: Session
    @Binding var importing: Bool
    @State private var editing: Profile?
    @State private var sharing: Profile?
    @State private var deleting: Profile?
    @State private var moving = false
    @State private var domain = ""
    @State private var note: String?

    var body: some View {
        VStack(spacing: 0) {
            if session.profiles.isEmpty {
                ContentUnavailableView {
                    Label("Server yoxdur", systemImage: "server.rack")
                } description: {
                    Text("vless:// linkini yapışdırın, ya da QR şəklini bura atın.")
                } actions: {
                    Button("Link və ya QR əlavə et") { importing = true }.buttonStyle(.borderedProminent)
                }
            } else { list }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary).padding(10) }
        }
        .toolbar {
            Button { session.probeAll() } label: { Label("Hamısını yoxla", systemImage: "speedometer") }
                .disabled(session.probing || session.profiles.isEmpty || tunnelOn)
                .help(tunnelOn ? "«Bütün trafik» açıqkən test düzgün nəticə vermir" : "Serverlərin cavab müddətini ölç")
            Button { moving = true } label: { Label("Domeni dəyiş", systemImage: "arrow.left.arrow.right") }
                .disabled(session.profiles.isEmpty || session.isBusy).help("Bütün serverlərin domenini dəyiş")
            Menu {
                Button("Link və ya QR…") { importing = true }
                Button("Əl ilə yaz…") { editing = .blank }
            } label: { Label("Əlavə et", systemImage: "plus") }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let text = urls.compactMap(QR.read).joined(separator: "\n")
            note = text.isEmpty ? "Şəkildə QR kod tapılmadı." : session.importLinks(text)
            return !text.isEmpty
        }
        .sheet(item: $editing) { EditServer(draft: $0) }
        .sheet(item: $sharing) { ShareServer(profile: $0) }
        .confirmationDialog("«\(deleting?.name ?? "")» silinsin?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { p in
            Button("Sil", role: .destructive) { session.remove(p) }
            Button("Ləğv et", role: .cancel) {}
        } message: { _ in Text("Link başqa yerdə saxlanmayıbsa, geri qaytarmaq olmayacaq.") }
        .alert("Bütün serverlərin domenini dəyiş", isPresented: $moving) {
            TextField("vpn.example.com", text: $domain)
            Button("Dəyiş") {
                let d = domain.trimmingCharacters(in: .whitespaces).lowercased()
                if !Profile.isValidDomain(d) { note = "Domen düzgün yazılmayıb." }
                else if session.moveAll(to: d) { note = "Bütün serverlər \(d) ünvanına keçdi."; domain = "" }
            }
            Button("Ləğv et", role: .cancel) {}
        } message: { Text("Ünvan, SNI və Host birlikdə dəyişir. Domen bloklananda lazım olur.") }
    }

    private var tunnelOn: Bool { session.isBusy && session.settings.tunnelMode == .tunnel }

    private var list: some View {
        List(selection: $session.selected) {
            ForEach(session.profiles) { p in
                HStack(spacing: 12) {
                    Image(systemName: session.active?.id == p.id ? "checkmark.circle.fill" : "server.rack")
                        .foregroundStyle(session.active?.id == p.id ? Color.bridge : .secondary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(.body.weight(.medium))
                        Text("\(p.address) · \(p.network.uppercased())").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    status(p)
                    Menu { actions(p) } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Əməliyyatlar")
                }
                .padding(.vertical, 5)
                .contextMenu { actions(p) }
                .tag(p.id)
            }
        }
    }

    @ViewBuilder private func status(_ p: Profile) -> some View {
        if session.probing { ProgressView().controlSize(.small) }
        else if let r = session.probes[p.id] {
            if let ms = r { Text("\(ms) ms").monospacedDigit().foregroundStyle(Color.bridge) }
            else { Text("Cavab yoxdur").foregroundStyle(Color.upload) }
        }
    }

    @ViewBuilder private func actions(_ p: Profile) -> some View {
        Button("Düzəlt…") { editing = p }.disabled(session.active?.id == p.id)
        Button("QR göstər…") { sharing = p }
        Button("Linki kopyala") { Clipboard.copySecret(p.link); note = "Link kopyalandı. Onu olan hər kəs VPN-dən istifadə edə bilər." }
        Divider()
        Button("Sil…", role: .destructive) { deleting = p }.disabled(session.active?.id == p.id)
    }
}

struct ImportSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var result: String?
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Server əlavə et").font(.title2.weight(.semibold))
            Text("vless:// linkini yapışdırın. Bir neçəsi varsa, hər birini ayrı sətirdə yazın.").foregroundStyle(.secondary)
            TextEditor(text: $text).font(.system(.callout, design: .monospaced)).frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
            if let result { Text(result).font(.callout).foregroundStyle(Color.upload) }
            HStack {
                Button("QR şəkli seç…") { choosing = true }
                Button("Panodan götür") {
                    text = NSPasteboard.general.string(forType: .string) ?? NSImage(pasteboard: .general).flatMap(QR.read) ?? ""
                    if text.isEmpty { result = "Panoda link və ya QR yoxdur." }
                }
                Spacer()
                Button("Ləğv et", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Əlavə et") {
                    let before = session.profiles.count
                    result = session.importLinks(text)
                    if session.profiles.count > before { dismiss() }
                }
                .keyboardShortcut(.defaultAction).disabled(text.isEmpty)
            }
        }
        .padding(20).frame(width: 520)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { r in
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            if let s = QR.read(url) { text = s } else { result = "Şəkildə QR kod tapılmadı." }
        }
    }
}

struct EditServer: View {
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    @State var draft: Profile
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Ad", text: $draft.name)
                TextField("Ünvan", text: $draft.address)
                TextField("Port", value: $draft.port, format: .number.grouping(.never))
                SecureField("UUID", text: $draft.userID)
                Picker("Növ", selection: $draft.network) { Text("WebSocket").tag("ws"); Text("XHTTP").tag("xhttp") }
                SecureField("Yol", text: $draft.path)
                TextField("SNI", text: $draft.sni, prompt: Text("Boşdursa ünvanla eynidir"))
                TextField("Host", text: $draft.host, prompt: Text("Boşdursa ünvanla eynidir"))
            }
            .formStyle(.grouped)
            HStack {
                if let error { Text(error).font(.callout).foregroundStyle(Color.upload) }
                Spacer()
                Button("Ləğv et", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Saxla") {
                    var p = draft
                    if p.sni.isEmpty { p.sni = p.address }
                    if p.host.isEmpty { p.host = p.sni }
                    if p.name.isEmpty { p.name = p.address }
                    error = p.problem
                    if error == nil, session.upsert(p) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 460, height: 440)
    }
}

struct ShareServer: View {
    let profile: Profile
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 14) {
            Text(profile.name).font(.title2.weight(.semibold))
            if let q = QR.make(profile.link) {
                Image(nsImage: q).interpolation(.none).resizable().frame(width: 260, height: 260).padding(12).background(.white, in: .rect(cornerRadius: 10))
            }
            Text("Telefonda v2rayNG ilə skan edin. Bu QR açardır, başqasına göndərməyin.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Bağla") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(22).frame(width: 340)
    }
}

enum QR {
    static func read(_ url: URL) -> String? { CIImage(contentsOf: url).flatMap(read) }
    static func read(_ image: NSImage) -> String? { image.tiffRepresentation.flatMap { CIImage(data: $0) }.flatMap(read) }
    static func read(_ image: CIImage) -> String? {
        let d = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let found = d?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
        return found.isEmpty ? nil : found.joined(separator: "\n")
    }
    static func make(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        guard let o = f.outputImage?.transformed(by: .init(scaleX: 8, y: 8)), let c = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return NSImage(cgImage: c, size: o.extent.size)
    }
}

enum Clipboard {
    /// Pano tarixçəsi proqramları bu işarəni görəndə məzmunu saxlamır.
    static func copySecret(_ s: String) {
        let p = NSPasteboard.general
        p.clearContents()
        p.setString(s, forType: .string)
        p.setString("", forType: .init("org.nspasteboard.ConcealedType"))
    }
}
