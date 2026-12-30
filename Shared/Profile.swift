import Foundation

/// Bir VLESS serveri. UUID və path sirdir: yalnız Keychain-də saxlanır, jurnala yazılmır.
struct Profile: Codable, Identifiable, Equatable, Hashable {
    enum Network: String, CaseIterable { case ws, xhttp, tcp }     // tcp yalnız Reality-dir

    var id = UUID()
    var name: String
    var address: String
    var port: Int
    var userID: String
    var network: String
    var path: String
    var host: String
    var sni: String
    var mode: String?            // yalnız xhttp
    var fingerprint: String?
    var publicKey: String?       // yalnız Reality
    var shortId: String?         // yalnız Reality

    /// Cloudflare-siz, birbaşa server: `sni` serverin özünü bənzətdiyi saytdır.
    var isReality: Bool { network == Network.tcp.rawValue }
    var kind: String { isReality ? "Reality" : network.uppercased() }
    static let vision = "xtls-rprx-vision"

    enum LinkError: LocalizedError, Equatable {
        case notVless, badAddress, badID, unsupported(String)
        var errorDescription: String? {
            switch self {
            case .notVless: "Bu, vless:// linki deyil."
            case .badAddress: "Linkdə ünvan və ya port səhvdir."
            case .badID: "Linkdəki UUID səhvdir."
            case .unsupported(let what): "Bu link növü dəstəklənmir: \(what)."
            }
        }
    }

    /// Yeni server formu üçün boş profil.
    static var blank: Profile {
        Profile(name: "", address: "", port: 443, userID: "", network: "ws", path: "/", host: "", sni: "")
    }

    init(id: UUID = UUID(), name: String, address: String, port: Int, userID: String, network: String,
         path: String, host: String, sni: String, mode: String? = nil, fingerprint: String? = nil,
         publicKey: String? = nil, shortId: String? = nil) {
        self.id = id; self.name = name; self.address = address; self.port = port; self.userID = userID
        self.network = network; self.path = path; self.host = host; self.sni = sni
        self.mode = mode; self.fingerprint = fingerprint; self.publicKey = publicKey; self.shortId = shortId
    }

    init(link: String) throws {
        guard let c = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme?.lowercased() == "vless" else { throw LinkError.notVless }
        guard let address = c.host, !address.isEmpty, let port = c.port, (1...65535).contains(port)
        else { throw LinkError.badAddress }
        guard let user = c.user, UUID(uuidString: user) != nil else { throw LinkError.badID }
        var q: [String: String] = [:]
        for item in c.queryItems ?? [] { if let v = item.value, !v.isEmpty { q[item.name] = v } }
        let security = q["security"] ?? "none"
        let type = q["type"] ?? "tcp"
        if security == "reality" {
            guard ["tcp", "raw"].contains(type), q["flow"] == Self.vision else { throw LinkError.unsupported("Reality, type=\(type)") }
            let title = c.fragment ?? "", sni = q["sni"] ?? ""
            self.init(name: title.isEmpty ? "Reality" : title, address: address, port: port, userID: user, network: "tcp", path: "/",
                      host: sni, sni: sni, fingerprint: q["fp"], publicKey: q["pbk"], shortId: q["sid"])
            if let problem { throw AppError(problem) }
            return
        }
        guard security == "tls" else { throw LinkError.unsupported("security=\(security)") }
        let network: String
        switch type {
        case "ws": network = "ws"
        case "xhttp", "splithttp": network = "xhttp"
        default: throw LinkError.unsupported("type=\(type)")
        }
        let sni = q["sni"] ?? q["host"] ?? address
        let title = c.fragment ?? ""
        self.init(name: title.isEmpty ? network.uppercased() : title, address: address, port: port, userID: user,
                  network: network, path: q["path"] ?? "/", host: q["host"] ?? sni, sni: sni,
                  mode: q["mode"], fingerprint: q["fp"])
    }

    /// Bir mətndə bir neçə link ola bilər (hər sətirdə biri).
    static func parse(_ text: String) -> (profiles: [Profile], error: Error?) {
        var out: [Profile] = [], failure: Error?
        for line in text.split(whereSeparator: \.isWhitespace) where !line.isEmpty {
            do { out.append(try Profile(link: String(line))) } catch { failure = failure ?? error }
        }
        if out.isEmpty, failure == nil { failure = LinkError.notVless }
        return (out, failure)
    }

    var link: String {
        var c = URLComponents()
        c.scheme = "vless"; c.user = userID; c.host = address; c.port = port; c.fragment = name
        var q = [("encryption", "none"), ("security", "tls"), ("type", network), ("sni", sni), ("host", host), ("path", path)]
        if isReality {
            q = [("encryption", "none"), ("security", "reality"), ("type", "tcp"), ("flow", Self.vision), ("sni", sni),
                 ("pbk", publicKey ?? ""), ("sid", shortId ?? "")]
        }
        if let mode { q.append(("mode", mode)) }
        if let fingerprint { q.append(("fp", fingerprint)) }
        c.queryItems = q.map { URLQueryItem(name: $0.0, value: $0.1) }
        // "+" bəzi tətbiqlərdə boşluq kimi oxunur
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.string ?? ""
    }

    var problem: String? {
        if !Self.isValidHost(address) { return "Ünvan düzgün deyil." }
        if !(1...65535).contains(port) { return "Port 1–65535 arasında olmalıdır." }
        if UUID(uuidString: userID) == nil { return "UUID düzgün deyil." }
        if !path.hasPrefix("/") { return "Yol «/» ilə başlamalıdır." }
        if !Self.isValidHost(sni) || !Self.isValidHost(host) { return "SNI və ya Host düzgün deyil." }
        if isReality, (publicKey ?? "").range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) == nil { return "Açıq açar düzgün deyil." }
        if isReality, (shortId ?? "").range(of: "^([0-9a-fA-F]{2}){0,8}$", options: .regularExpression) == nil { return "Qısa ID düzgün deyil." }
        if Network(rawValue: network) == nil { return "Növ düzgün deyil." }
        return nil
    }

    /// Domen bloklananda bir addımla keçid: ünvan, SNI və Host birlikdə dəyişir.
    /// Reality-yə aid deyil: onun ünvanı serverin öz IP-sidir.
    mutating func move(to domain: String) { if !isReality { address = domain; sni = domain; host = domain } }

    static func isValidDomain(_ s: String) -> Bool {
        s.range(of: #"^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,}$"#, options: .regularExpression) != nil
    }

    static func isIPv4(_ s: String) -> Bool { var a = in_addr(); return inet_pton(AF_INET, s, &a) == 1 }
    static func isValidHost(_ s: String) -> Bool { isValidDomain(s) || isIPv4(s) }

    /// Jurnal sətirlərindən sirləri silir.
    func redact(_ line: String) -> String {
        var s = line.replacingOccurrences(of: userID, with: "•••", options: .caseInsensitive)
        if path.count > 1 { s = s.replacingOccurrences(of: path, with: "/•••") }
        return s
    }
}
