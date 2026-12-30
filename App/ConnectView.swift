import Charts
import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var session: Session
    let addServer: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                BridgeView(state: session.state, speed: (session.samples.last.map { $0.down + $0.up }) ?? 0,
                           server: session.active?.address ?? session.profiles.first { $0.id == session.selected }?.address ?? "Server")
                VStack(spacing: 12) {
                    Text(session.title).font(.system(size: 30, weight: .semibold))
                    TimelineView(.periodic(from: .now, by: 1)) { t in
                        Text(session.since.map { Fmt.duration(t.date.timeIntervalSince($0)) } ?? hint)
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    if session.profiles.isEmpty {
                        Button("Server əlavə et", action: addServer).buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Button { session.toggle() } label: { Text(session.action).frame(minWidth: 120) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                            .tint(session.state == .off ? .bridge : .gray)
                            .disabled(session.state == .stopping)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                if session.needsApproval { approval }
                else if let m = session.message {
                    Label(m, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.upload)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if session.state == .on { traffic }
                if !session.profiles.isEmpty { options }
            }
            .padding(24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    private var hint: String {
        switch session.state {
        case .off: session.profiles.isEmpty ? "Başlamaq üçün server lazımdır" : "İnternet VPN-siz, birbaşadır"
        case .on: ""
        default: "Server yoxlanılır"
        }
    }

    private var approval: some View {
        GroupBox {
            HStack(alignment: .top, spacing: 14) {
                Text("«Bütün trafik» rejimi sistem icazəsi istəyir. Açılan pəncərədə **Körpü**-nü aktiv edin, sonra yenidən **Qoş** basın.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Ayarları aç") { SMSettings.open() }
            }
            .padding(8)
        }
    }

    private var traffic: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                stat("Endirmə", Fmt.speed(session.samples.last?.down ?? 0), "Cəmi \(Fmt.bytes(Double(session.total.down)))", .bridge)
                stat("Göndərmə", Fmt.speed(session.samples.last?.up ?? 0), "Cəmi \(Fmt.bytes(Double(session.total.up)))", .upload)
                stat("Gecikmə", session.latency.map { "\($0) ms" } ?? "—", "Serverə və geri", nil)
                stat("Görünən IP", session.exit?.ip ?? "—", session.exit.map { Fmt.country($0.country) } ?? "Yoxlanılır", nil)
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
            .frame(height: 110)
            .accessibilityLabel("Son bir dəqiqənin sürəti")
        }
    }

    private func stat(_ name: String, _ value: String, _ sub: String, _ color: Color?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 7, height: 7) }
                Text(name).foregroundStyle(.secondary)
            }
            .font(.callout)
            Text(value).font(.title3.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
            Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var options: some View {
        Form {
            Picker("Server", selection: $session.selected) {
                ForEach(session.profiles) { p in Text("\(p.name) · \(p.network.uppercased())").tag(Optional(p.id)) }
            }
            Picker("Nə keçsin", selection: $session.settings.mode) {
                Text("Brauzer və proqramlar").tag("proxy")
                Text("Bütün trafik").tag("tunnel")
            }
            .pickerStyle(.segmented)
            Text(session.settings.tunnelMode == .proxy
                 ? "Sistem proksisi ilə işləyir. Terminal və bəzi oyunlar VPN-dən kənarda qalır."
                 : "Terminal və oyunlar daxil hər şey VPN-dən keçir. İlk dəfə sistem icazəsi lazımdır.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .disabled(session.isBusy)
    }
}
