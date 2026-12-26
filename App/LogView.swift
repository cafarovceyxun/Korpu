import SwiftUI

struct LogView: View {
    @EnvironmentObject var session: Session
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    var body: some View {
        Group {
            if session.log.isEmpty {
                ContentUnavailableView("Jurnal boşdur", systemImage: "text.alignleft", description: Text("Qoşulma hadisələri və Xray xəbərdarlıqları burada görünəcək."))
            } else {
                ScrollViewReader { r in
                    List(session.log) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(Self.time.string(from: l.time)).foregroundStyle(.secondary)
                            Text(l.text).textSelection(.enabled)
                        }
                        .font(.system(.callout, design: .monospaced)).id(l.id)
                    }
                    .onChange(of: session.log.last?.id) { _, id in if let id { r.scrollTo(id) } }
                }
            }
        }
        .toolbar {
            Button {
                let p = NSPasteboard.general; p.clearContents()
                p.setString(session.log.map { "\(Self.time.string(from: $0.time)) \($0.text)" }.joined(separator: "\n"), forType: .string)
            } label: { Label("Kopyala", systemImage: "doc.on.doc") }.disabled(session.log.isEmpty)
            Button { session.clearLog() } label: { Label("Təmizlə", systemImage: "trash") }.disabled(session.log.isEmpty)
        }
    }
}
