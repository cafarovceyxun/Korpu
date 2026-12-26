import SwiftUI

extension Color {
    /// Dəniz yaşılı: işıqlı və qaranlıq rejimdə ayrı ton.
    static let bridge = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.31, green: 0.80, blue: 0.73, alpha: 1)
            : NSColor(srgbRed: 0.02, green: 0.48, blue: 0.45, alpha: 1)
    })
    static let upload = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.98, green: 0.72, blue: 0.40, alpha: 1)
            : NSColor(srgbRed: 0.76, green: 0.40, blue: 0.05, alpha: 1)
    })
}

enum Fmt {
    static func bytes(_ n: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = max(0, n), i = 0
        while v >= 1000, i < units.count - 1 { v /= 1000; i += 1 }
        return (i == 0 || v >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")) + " " + units[i]
    }
    static func speed(_ n: Double) -> String { bytes(n) + "/san" }
    static func duration(_ s: TimeInterval) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
    }
    static func country(_ code: String) -> String {
        Locale(identifier: "az").localizedString(forRegionCode: code) ?? code
    }
}

extension Session {
    var title: String {
        switch state {
        case .off: "Ayrılıb"
        case .connecting: "Qoşulur…"
        case .on: "Qoşulub"
        case .reconnecting: "Yenidən qoşulur…"
        case .stopping: "Ayrılır…"
        }
    }
    var action: String {
        switch state {
        case .off: "Qoş"
        case .on: "Ayır"
        default: "Dayandır"
        }
    }
    var menuIcon: String {
        switch state {
        case .on: "lock.shield.fill"
        case .off: "lock.shield"
        default: "shield.lefthalf.filled"
        }
    }
}
