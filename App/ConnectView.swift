import Charts
import SwiftUI

/// Mac ilə server arasında körpü: ayrılanda arası boşdur, qoşulanda tağ bütövləşir
/// və üzərindən real sürətə uyğun trafik keçir.
struct BridgeView: View {
    let state: Session.State
    let speed: Double
    let server: String
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || state == .off)) { t in
            Canvas { g, size in draw(&g, size, t.date.timeIntervalSinceReferenceDate) }
        }
        .frame(height: 150)
        .overlay(alignment: .bottom) {
            HStack {
                Text("Bu Mac").frame(width: 170)
                Spacer()
                Text(server).lineLimit(1).truncationMode(.middle).frame(width: 170)
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ now: Double) {
        let y = size.height - 46, a = CGPoint(x: 85, y: y), b = CGPoint(x: size.width - 85, y: y)
        let top = CGPoint(x: size.width / 2, y: -y * 0.72)
        func point(_ t: Double) -> CGPoint {
            let u = 1 - t
            return CGPoint(x: u * u * a.x + 2 * u * t * top.x + t * t * b.x, y: u * u * a.y + 2 * u * t * top.y + t * t * b.y)
        }
        func arc(_ from: Double, _ to: Double) -> Path {
            Path { p in
                p.move(to: point(from))
                for i in 1...40 { p.addLine(to: point(from + (to - from) * Double(i) / 40)) }
            }
        }
        let on = state == .on, busy = state == .connecting || state == .reconnecting
        // Yol və asqı xətləri
        g.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(.secondary.opacity(on ? 0.45 : 0.2)), lineWidth: 2)
        for i in 1..<16 {
            let t = Double(i) / 16, p = point(t)
            if !on, abs(t - 0.5) < 0.22 { continue }
            g.stroke(Path { $0.move(to: p); $0.addLine(to: CGPoint(x: p.x, y: y)) },
                     with: .color(on ? Color.bridge.opacity(0.35) : .secondary.opacity(0.2)), lineWidth: 1)
        }
        let style = StrokeStyle(lineWidth: 4, lineCap: .round)
        if on {
            g.stroke(arc(0, 1), with: .color(.bridge), style: style)
            if !still {
                let n = speed < 1000 ? 1 : min(9, 2 + Int(log10(speed)))
                for i in 0..<n {
                    let p = point((now * 0.22 + Double(i) / Double(n)).truncatingRemainder(dividingBy: 1))
                    g.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(.white))
                    g.stroke(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(.bridge), lineWidth: 2)
                }
            }
        } else {
            let reach = busy ? 0.30 + 0.17 * (still ? 1 : (sin(now * 3) + 1) / 2) : 0.28
            let c: Color = busy ? .bridge : .secondary.opacity(0.4)
            g.stroke(arc(0, reach), with: .color(c), style: style)
            g.stroke(arc(1, 1 - reach), with: .color(c), style: style)
        }
        for p in [a, b] {
            g.fill(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)), with: .color(on || busy ? .bridge : .secondary))
        }
    }
}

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
