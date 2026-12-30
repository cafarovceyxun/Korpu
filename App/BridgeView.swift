import SwiftUI

/// Cihazla server arasında körpü: ayrılanda arası boşdur, qoşulanda tağ bütövləşir
/// və üzərindən real sürətə uyğun trafik keçir.
struct BridgeView: View {
    let state: Session.State
    let speed: Double
    let server: String
    #if os(macOS)
    private let device = "Bu Mac", inset = 85.0
    #else
    private let device = UIDevice.current.userInterfaceIdiom == .pad ? "Bu iPad" : "Bu iPhone", inset = 70.0
    #endif
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || state == .off)) { t in
            Canvas { g, size in draw(&g, size, t.date.timeIntervalSinceReferenceDate) }
        }
        .frame(height: 150)
        .overlay(alignment: .bottom) {
            HStack {
                Text(device).frame(width: inset * 2)
                Spacer()
                Text(server).lineLimit(1).truncationMode(.middle).frame(width: inset * 2)
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityHidden(true)
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ now: Double) {
        let y = size.height - 46, a = CGPoint(x: inset, y: y), b = CGPoint(x: size.width - inset, y: y)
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
