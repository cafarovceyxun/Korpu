import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct ServersView: View {
    @EnvironmentObject var session: Session
    @Binding var importing: Import?
    @State private var editing: Profile?
    @State private var sharing: Profile?
    @State private var deleting: Profile?
    @State private var moving = false
    @State private var domain = ""
    @State private var note: String?

    var body: some View {
        List {
            Section {
                ForEach(session.profiles) { row($0) }
            } footer: {
                if session.isBusy, !session.profiles.isEmpty { Text("Serveri dəyişmək və ya yoxlamaq üçün əvvəlcə bağlantını ayırın.") }
            }
        }
        .overlay {
            if session.profiles.isEmpty {
                ContentUnavailableView {
                    Label("Server yoxdur", systemImage: "server.rack")
                } description: {
                    Text("vless:// linkini yapışdırın, ya da QR kodu skan edin.")
                } actions: {
                    Button("Link və ya QR əlavə et") { importing = Import() }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Serverlər")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { session.probeAll() } label: { Label("Hamısını yoxla", systemImage: "speedometer") }
                    .disabled(session.probing || session.profiles.isEmpty || session.isBusy)
                Menu {
                    Button("Link və ya QR…", systemImage: "qrcode") { importing = Import() }
                    Button("Əl ilə yaz…", systemImage: "square.and.pencil") { editing = .blank }
                    Divider()
                    Button("Domeni dəyiş…", systemImage: "arrow.left.arrow.right") { moving = true }
                        .disabled(session.profiles.isEmpty || session.isBusy)
                } label: { Label("Əlavə et", systemImage: "plus") }
            }
        }
        .sheet(item: $editing) { EditServer(draft: $0) }
        .sheet(item: $sharing) { ShareServer(profile: $0) }
        .confirmationDialog("«\(deleting?.name ?? "")» silinsin?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { p in
            Button("Sil", role: .destructive) { session.remove(p) }
            Button("Ləğv et", role: .cancel) {}
        } message: { _ in Text("Link başqa yerdə saxlanmayıbsa, geri qaytarmaq olmayacaq.") }
        .alert("Bütün serverlərin domenini dəyiş", isPresented: $moving) {
            TextField("vpn.example.com", text: $domain).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Dəyiş") {
                let d = domain.trimmingCharacters(in: .whitespaces).lowercased()
                if !Profile.isValidDomain(d) { note = "Domen düzgün yazılmayıb." }
                else if session.moveAll(to: d) { note = "Bütün serverlər \(d) ünvanına keçdi."; domain = "" }
            }
            Button("Ləğv et", role: .cancel) {}
        } message: { Text("Ünvan, SNI və Host birlikdə dəyişir. Domen bloklananda lazım olur.") }
        .alert(note ?? "", isPresented: .init(get: { note != nil }, set: { if !$0 { note = nil } })) { Button("Oldu") {} }
    }

    private func row(_ p: Profile) -> some View {
        Button { if !session.isBusy { session.selected = p.id } } label: {
            HStack(spacing: 12) {
                Image(systemName: session.selected == p.id ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(session.selected == p.id ? Color.bridge : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).foregroundStyle(.primary)
                    Text("\(p.address) · \(p.kind)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                status(p)
                Menu { actions(p) } label: { Image(systemName: "ellipsis").frame(width: 32, height: 32).contentShape(.rect) }
                    .accessibilityLabel("\(p.name): əməliyyatlar")
            }
        }
        .tint(.primary)
        .accessibilityAddTraits(session.selected == p.id ? .isSelected : [])
        .contextMenu { actions(p) }
        .swipeActions { Button("Sil") { deleting = p }.tint(.red).disabled(session.active?.id == p.id) }
    }

    @ViewBuilder private func status(_ p: Profile) -> some View {
        if session.probing { ProgressView() }
        else if let r = session.probes[p.id] {
            if let ms = r { Text("\(ms) ms").monospacedDigit().foregroundStyle(Color.bridge) }
            else { Text("Cavab yoxdur").font(.subheadline).foregroundStyle(Color.upload) }
        }
    }

    @ViewBuilder private func actions(_ p: Profile) -> some View {
        Button("Düzəlt…", systemImage: "pencil") { editing = p }.disabled(session.active?.id == p.id)
        Button("QR göstər…", systemImage: "qrcode") { sharing = p }
        Button("Linki kopyala", systemImage: "doc.on.doc") {
            // Link açardır: başqa cihazlara ötürülmür və iki dəqiqədən sonra panodan silinir.
            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: p.link]],
                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
            note = "Link kopyalandı. Onu olan hər kəs VPN-dən istifadə edə bilər."
        }
        Button("Sil…", systemImage: "trash", role: .destructive) { deleting = p }.disabled(session.active?.id == p.id)
    }
}

struct ImportSheet: View {
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    @State private var result: String?
    @State private var scanning = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("vless://…", text: $text, axis: .vertical).lineLimit(3...8)
                        .font(.callout.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    PasteButton(payloadType: String.self) { s in Task { @MainActor in text = s.joined(separator: "\n"); result = nil } }
                } footer: { Text("Bir neçə link varsa, hər birini ayrı sətirdə yazın.") }
                Section {
                    if DataScannerViewController.isSupported {
                        Button("QR kodu skan et", systemImage: "qrcode.viewfinder") { scanning = true }
                    }
                    PhotosPicker(selection: $photo, matching: .images) { Label("QR şəkli seç", systemImage: "photo") }
                }
                if let result { Text(result).foregroundStyle(Color.upload) }
            }
            .navigationTitle("Server əlavə et").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Ləğv et") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Əlavə et") { add(text) }.disabled(text.isEmpty) }
            }
            .fullScreenCover(isPresented: $scanning) {
                Scanner { s in scanning = false; if let s { text = s; add(s) } }.ignoresSafeArea()
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    photo = nil
                    if let s = data.flatMap({ CIImage(data: $0) }).flatMap(QR.read) { text = s; result = nil } else { result = "Şəkildə QR kod tapılmadı." }
                }
            }
        }
    }

    private func add(_ s: String) {
        let before = session.profiles.count
        result = session.importLinks(s)
        if session.profiles.count > before { dismiss() }
    }
}

/// Kamera ilə QR oxuyur; icazə yoxdursa və ya bağlansa nil verir.
struct Scanner: View {
    let done: (String?) -> Void
    @State private var denied = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            if denied {
                ContentUnavailableView {
                    Label("Kamera icazəsi yoxdur", systemImage: "camera")
                } description: { Text("Ayarlarda Körpü üçün kameranı açın, ya da QR şəklini seçin.") } actions: {
                    Button("Ayarları aç") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(.borderedProminent)
                }
                .environment(\.colorScheme, .dark)
            } else { Camera(done: done) }
            Button("Bağla") { done(nil) }.buttonStyle(.borderedProminent).padding(.top, 64).padding(.trailing, 20)
        }
        .task { denied = await !AVCaptureDevice.requestAccess(for: .video) }
    }

    private struct Camera: UIViewControllerRepresentable {
        let done: (String?) -> Void

        func makeUIViewController(context: Context) -> DataScannerViewController {
            let c = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
            c.delegate = context.coordinator
            return c
        }
        func updateUIViewController(_ c: DataScannerViewController, context: Context) { try? c.startScanning() }
        func makeCoordinator() -> Coordinator { Coordinator(done: done) }

        final class Coordinator: NSObject, DataScannerViewControllerDelegate {
            private var done: ((String?) -> Void)?
            init(done: @escaping (String?) -> Void) { self.done = done }
            func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
                for case .barcode(let b) in items {
                    guard let text = b.payloadStringValue, let done else { continue }
                    self.done = nil
                    s.stopScanning()
                    done(text)
                }
            }
        }
    }
}

struct EditServer: View {
    @EnvironmentObject var session: Session
    @Environment(\.dismiss) private var dismiss
    @State var draft: Profile
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("Ad") { TextField("Evim", text: $draft.name) }
                Group {
                    LabeledContent("Ünvan") { TextField("vpn.example.com", text: $draft.address).keyboardType(.URL) }
                    LabeledContent("Port") { TextField("443", value: $draft.port, format: .number.grouping(.never)).keyboardType(.numberPad) }
                    LabeledContent("UUID") { SecureField("Məcburi", text: $draft.userID) }
                    Picker("Növ", selection: $draft.network) { Text("WebSocket").tag("ws"); Text("XHTTP").tag("xhttp"); Text("Reality").tag("tcp") }
                    if draft.isReality {
                        LabeledContent("Açıq açar") { TextField("Məcburi", text: $draft.publicKey ?? "") }
                        LabeledContent("Qısa ID") { TextField("Serverdəki kimi", text: $draft.shortId ?? "") }
                        LabeledContent("Bənzədiyi sayt") { TextField("example.com", text: $draft.sni).keyboardType(.URL) }
                    } else {
                        LabeledContent("Yol") { SecureField("/", text: $draft.path) }
                        LabeledContent("SNI") { TextField("Boşdursa ünvanla eynidir", text: $draft.sni).keyboardType(.URL) }
                        LabeledContent("Host") { TextField("Boşdursa ünvanla eynidir", text: $draft.host).keyboardType(.URL) }
                    }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                if let error { Text(error).foregroundStyle(Color.upload) }
            }
            .multilineTextAlignment(.trailing)
            .navigationTitle(draft.name.isEmpty ? "Yeni server" : draft.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Ləğv et") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Saxla", action: save) }
            }
        }
    }

    private func save() {
        var p = draft
        p.tidy()
        if p.name.isEmpty { p.name = p.address }
        error = p.problem
        if error == nil, session.upsert(p) { dismiss() }
    }
}

struct ShareServer: View {
    let profile: Profile
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let q = QR.make(profile.link) {
                    Image(uiImage: q).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 280).padding(14)
                        .background(.white, in: .rect(cornerRadius: 12)).accessibilityLabel("Serverin QR kodu")
                }
                Text("Başqa cihazda Körpü ilə skan edin. Bu QR açardır, başqasına göndərməyin.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(24)
            .navigationTitle(profile.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bağla") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
