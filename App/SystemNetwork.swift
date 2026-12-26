import Foundation

/// Sistem proksisi və DNS. Dəyişməzdən əvvəlki vəziyyət diskdə saxlanır: tətbiq çöksə,
/// növbəti açılışda bərpa olunur, yoxsa Mac ölü proksiyə baxıb internetsiz qalardı.
enum SystemNetwork {
    struct Proxy: Codable, Equatable { var service, kind: String; var enabled: Bool; var server, port: String }
    struct DNS: Codable, Equatable { var service: String; var servers: [String] }
    struct Saved: Codable, Equatable { var proxies: [Proxy] = []; var dns: [DNS] = [] }

    static let kinds = ["webproxy", "securewebproxy", "socksfirewallproxy"]
    private static let key = "savedNetwork"

    static var isModified: Bool { UserDefaults.standard.data(forKey: key) != nil }

    static func useProxy(port: Int) throws {
        guard !isModified else { return }
        let services = try hardwareServices()
        try save(Saved(proxies: services.flatMap { s in try kinds.map { try readProxy(s, $0) } }))
        try applying { for s in services { for k in kinds { try run(["-set\(k)", s, "127.0.0.1", String(port)]) } } }
    }

    static func useDNS(_ servers: [String]) throws {
        guard !isModified else { return }
        let services = try hardwareServices()
        try save(Saved(dns: services.map { try readDNS($0) }))
        try applying { for s in services { try run(["-setdnsservers", s] + servers) } }
    }

    static func restore() throws {
        guard let data = UserDefaults.standard.data(forKey: key) else { return }
        let saved = try JSONDecoder().decode(Saved.self, from: data)
        let existing = Set(try hardwareServices())
        var failure: Error?
        // Bir sətir alınmasa da qalanları bərpa edirik, yoxsa internet yarımçıq ayarda qalar.
        func attempt(_ args: [String]) { do { try run(args) } catch { failure = error } }
        for e in saved.proxies where existing.contains(e.service) {
            if !e.server.isEmpty, e.port != "0" { attempt(["-set\(e.kind)", e.service, e.server, e.port]) }
            attempt(["-set\(e.kind)state", e.service, e.enabled ? "on" : "off"])
        }
        for d in saved.dns where existing.contains(d.service) {
            attempt(["-setdnsservers", d.service] + (d.servers.isEmpty ? ["empty"] : d.servers))
        }
        if let failure { throw failure }
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func readProxy(_ service: String, _ kind: String) throws -> Proxy {
        var f: [String: String] = [:]
        for line in try run(["-get\(kind)", service]).split(separator: "\n") {
            let p = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count == 2 { f[p[0]] = p[1] }
        }
        return Proxy(service: service, kind: kind, enabled: f["Enabled"] == "Yes", server: f["Server"] ?? "", port: f["Port"] ?? "0")
    }

    static func readDNS(_ service: String) throws -> DNS {
        // Ayar boşdursa networksetup IP yox, izah cümləsi qaytarır.
        let lines = try run(["-getdnsservers", service]).split(separator: "\n").map(String.init)
        return DNS(service: service, servers: lines.filter { !$0.contains(" ") && ($0.contains(".") || $0.contains(":")) })
    }

    static func hardwareServices() throws -> [String] { parseServices(try run(["-listnetworkserviceorder"])) }

    /// Yalnız real qurğusu olan, söndürülməmiş xidmətlər (V2BOX kimi VPN sətirləri yox).
    static func parseServices(_ text: String) -> [String] {
        var out: [String] = [], current: String?
        for line in text.split(separator: "\n").map(String.init) {
            if line.hasPrefix("(Hardware Port:") {
                if let name = current, let r = line.range(of: "Device: "),
                   !line[r.upperBound...].dropLast().trimmingCharacters(in: .whitespaces).isEmpty { out.append(name) }
                current = nil
            } else if line.hasPrefix("("), let end = line.firstIndex(of: ")") {
                current = line[..<end] == "(*" ? nil : line[line.index(after: end)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return out
    }

    private static func save(_ s: Saved) throws { UserDefaults.standard.set(try JSONEncoder().encode(s), forKey: key) }

    private static func applying(_ body: () throws -> Void) throws {
        do { try body() } catch { try? restore(); throw error }
    }

    @discardableResult
    private static func run(_ args: [String]) throws -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw AppError("Şəbəkə ayarı dəyişmədi: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return text
    }
}
