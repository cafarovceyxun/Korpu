import Charts
import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var session: Session
    let addServer: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                BridgeView(state: session.state, speed: (session.samples.last.map { $0.down + $0.up }) ?? 0,
                           server: session.active?.address ?? session.profiles.first { $0.id == session.selected }?.address ?? "Server")
                VStack(spacing: 12) {
                    Text(session.title).font(.largeTitle.weight(.semibold))
                    TimelineView(.periodic(from: .now, by: 1)) { t in
                        Text(session.since.map { Fmt.duration(t.date.timeIntervalSince($0)) } ?? hint)
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    button
                }
                if let m = session.message {
                    Label(m, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.upload)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !session.profiles.isEmpty { server }
                if session.state == .on { traffic }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Körpü").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var button: some View {
        if session.profiles.isEmpty {
            Button(action: addServer) { Text("Server əlavə et").frame(maxWidth: 260) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        } else if session.state == .off {
            Button { session.toggle() } label: { Text(session.action).frame(maxWidth: 260) }
                .buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            Button { session.toggle() } label: { Text(session.action).frame(maxWidth: 260) }
                .buttonStyle(.bordered).tint(.primary).controlSize(.large)
                .disabled(session.state == .stopping)
        }
    }

    private var hint: String {
        switch session.state {
        case .off: session.profiles.isEmpty ? "Başlamaq üçün server lazımdır" : "İnternet VPN-siz, birbaşadır"
        case .on: " "
        default: "Server yoxlanılır"
        }
    }

    private var server: some View {
        HStack {
            Text("Server")
            Spacer()
            Picker("Server", selection: $session.selected) {
                ForEach(session.profiles) { p in Text("\(p.name) · \(p.network.uppercased())").tag(Optional(p.id)) }
            }
            .labelsHidden().disabled(session.isBusy)
        }
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 6)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 12))
    }

    private var traffic: some View {
        VStack(alignment: .leading, spacing: 18) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 18) {
                GridRow {
                    stat("Endirmə", Fmt.speed(session.samples.last?.down ?? 0), "Cəmi \(Fmt.bytes(Double(session.down)))", .bridge)
                    stat("Göndərmə", Fmt.speed(session.samples.last?.up ?? 0), "Cəmi \(Fmt.bytes(Double(session.up)))", .upload)
                }
                GridRow {
                    stat("Gecikmə", session.latency.map { "\($0) ms" } ?? "—", "Serverə və geri", nil)
                    stat("Görünən IP", session.exit?.ip ?? "—", session.exit.map { Fmt.country($0.country) } ?? "Yoxlanılır", nil)
                }
            }
            Chart {
                ForEach(session.samples) { s in
                    AreaMark(x: .value("Saniyə", s.id), y: .value("Sürət", s.down), series: .value("Növ", "Endirmə"), stacking: .unstacked)
                        .foregroundStyle(Color.bridge.opacity(0.18))
                    LineMark(x: .value("Saniyə", s.id), y: .value("Sürət", s.down), series: .value("Növ", "Endirmə")).foregroundStyle(Color.bridge)
                    LineMark(x: .value("Saniyə", s.id), y: .value("Sürət", s.up), series: .value("Növ", "Göndərmə")).foregroundStyle(Color.upload)
                }
            }
            .chartXAxis(.hidden)
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYScale(domain: 0...max(50_000, (session.samples.map { max($0.down, $0.up) }.max() ?? 0) * 1.1))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine()
                    AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.speed(d)) } }
                }
            }
            .frame(height: 120)
            .accessibilityLabel("Son bir dəqiqənin sürəti")
        }
    }

    private func stat(_ name: String, _ value: String, _ sub: String, _ color: Color?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 7, height: 7) }
                Text(name).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            Text(value).font(.title3.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).textSelection(.enabled)
            Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
