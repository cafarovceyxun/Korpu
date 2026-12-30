import SwiftUI

extension Color {
    /// Dəniz yaşılı: işıqlı və qaranlıq rejimdə ayrı ton.
    static let bridge = pair(light: (0.02, 0.48, 0.45), dark: (0.31, 0.80, 0.73))
    static let upload = pair(light: (0.76, 0.40, 0.05), dark: (0.98, 0.72, 0.40))

    private static func pair(light l: (Double, Double, Double), dark d: (Double, Double, Double)) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { t in
            let c = t.userInterfaceStyle == .dark ? d : l
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
        #endif
    }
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
    #if os(macOS)
    var menuIcon: String {
        switch state {
        case .on: "lock.shield.fill"
        case .off: "lock.shield"
        default: "shield.lefthalf.filled"
        }
    }
    #endif
}
