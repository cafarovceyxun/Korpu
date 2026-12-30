import SwiftUI

struct LogView: View {
    @EnvironmentObject var session: Session
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    private func stamp(_ l: Session.LogLine) -> String { Self.time.string(from: Date(timeIntervalSince1970: Double(l.time))) }

    var body: some View {
        ScrollViewReader { r in
            List(session.log) { l in
                VStack(alignment: .leading, spacing: 2) {
                    Text(stamp(l)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Text(l.text).font(.footnote.monospaced()).textSelection(.enabled)
                }
                .id(l.id)
            }
            .listStyle(.plain)
            .onChange(of: session.log.last?.id) { _, id in if let id { r.scrollTo(id) } }
        }
        .overlay {
            if session.log.isEmpty {
                ContentUnavailableView("Jurnal boşdur", systemImage: "text.alignleft", description: Text("Qoşulma hadisələri və Xray xəbərdarlıqları burada görünəcək."))
            }
        }
        .navigationTitle("Jurnal")
        .toolbar {
            Button { UIPasteboard.general.string = session.log.map { "\(stamp($0)) \($0.text)" }.joined(separator: "\n") } label: { Label("Kopyala", systemImage: "doc.on.doc") }
                .disabled(session.log.isEmpty)
            Button { session.clearLog() } label: { Label("Təmizlə", systemImage: "trash") }.disabled(session.log.isEmpty)
        }
    }
}
