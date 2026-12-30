import Foundation

enum Net {
    struct Exit: Equatable { var ip: String; var country: String }
    struct Counters: Equatable { var down: Int64 = 0; var up: Int64 = 0 }

    /// Proksi portu verilməyibsə sistemin öz marşrutu ilə gedir (bütün trafik rejimi).
    private static func session(proxy port: Int?, timeout: Double) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout
        c.connectionProxyDictionary = port.map {
            ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": $0, "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": $0]
        } ?? [:]
        return URLSession(configuration: c)
    }

    /// Tunelin həqiqətən işlədiyini yoxlayır; millisaniyə qaytarır, işləmirsə nil.
    /// Birinci sorğu əl sıxmanı da ölçür, ona görə göstərilən rəqəm ikincidəndir.
    static func latency(proxy port: Int?, timeout: Double = 10) async -> Int? {
        let s = session(proxy: port, timeout: timeout)
        defer { s.invalidateAndCancel() }
        var ms: Int?
        for _ in 0..<2 {
            let t = ContinuousClock.now
            guard let (_, r) = try? await s.data(from: URL(string: "https://www.gstatic.com/generate_204")!),
                  (r as? HTTPURLResponse)?.statusCode == 204 else { return nil }
            let d = (ContinuousClock.now - t).components
            ms = Int(d.seconds * 1000 + d.attoseconds / 1_000_000_000_000_000)
        }
        return ms
    }

    static func exit(proxy port: Int?) async -> Exit? {
        let s = session(proxy: port, timeout: 10)
        defer { s.invalidateAndCancel() }
        guard let (d, _) = try? await s.data(from: URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!) else { return nil }
        return parseTrace(String(decoding: d, as: UTF8.self))
    }

    static func parseTrace(_ text: String) -> Exit? {
        var f: [Substring: Substring] = [:]
        for l in text.split(separator: "\n") { if let i = l.firstIndex(of: "=") { f[l[..<i]] = l[l.index(after: i)...] } }
        guard let ip = f["ip"] else { return nil }
        return Exit(ip: String(ip), country: f["loc"].map(String.init) ?? "")
    }

    static func counters() async -> Counters? {
        let s = session(proxy: nil, timeout: 2)
        defer { s.invalidateAndCancel() }
        guard let (d, _) = try? await s.data(from: URL(string: "http://127.0.0.1:\(Ports.metrics)/debug/vars")!) else { return nil }
        return parseCounters(d)
    }

    static func parseCounters(_ d: Data) -> Counters? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let v = ((j["stats"] as? [String: Any])?["outbound"] as? [String: Any])?["vpn"] as? [String: Any] else { return nil }
        return Counters(down: (v["downlink"] as? NSNumber)?.int64Value ?? 0, up: (v["uplink"] as? NSNumber)?.int64Value ?? 0)
    }

    struct Hit { var ip: String; var route: Route; var ms: Int; var privateDNS = true }

    /// Hər serverə işləyən yolu tapır: hamısı bir müvəqqəti Xray prosesində, hər yol öz portunda. Cavab verməyən server nəticədə olmur.
    static func probe(_ profiles: [Profile]) async throws -> [UUID: Hit] {
        // Eyni domen bir dəfə axtarılır.
        let places = Set(profiles.map { Lookup.Place(host: $0.address, port: $0.port) })
        let found = await withTaskGroup(of: (Lookup.Place, Lookup.Answer?).self) { g in
            for p in places { g.addTask { (p, await Lookup.find(p)) } }
            var r: [Lookup.Place: Lookup.Answer] = [:]
            for await (p, a) in g { r[p] = a }
            return r
        }
        var list: [(profile: Profile, route: Route, ech: String, port: Int)] = []
        for p in profiles {
            let a = found[.init(host: p.address, port: p.port)]
            let first = Route.last(p.id)
            var target = p
            if let a { target.address = a.ip }
            for route in [first] + Route.allCases.filter({ $0 != first }) where route != .ech || !(a?.ech ?? "").isEmpty {
                if let port = XrayProcess.freePort() { list.append((target, route, a?.ech ?? "", port)) }
            }
        }
        let entries = list, config = try XrayConfig.probe(entries)
        let xray = XrayProcess()
        try await offMain { try xray.start(binary: LocalRunner.binary, config: config, ports: entries.map(\.port), redact: { $0 }) }
        let out = await withTaskGroup(of: (UUID, Hit?).self) { g in
            for p in profiles { g.addTask { (p.id, await race(entries.filter { $0.profile.id == p.id })) } }
            var r: [UUID: Hit] = [:]
            for await (id, hit) in g { if var hit, let p = profiles.first(where: { $0.id == id }) {
                hit.privateDNS = found[.init(host: p.address, port: p.port)]?.private ?? false
                hit.route.remember(id)
                r[id] = hit
            } }
            return r
        }
        try? await offMain { xray.stop() }
        return out
    }

    /// Yollar 1,5 saniyə fərqlə başlayır, ilk işləyən seçilir: bağlanmış yol cavabsız qalır və onu axıra qədər gözləmək olmaz.
    private static func race(_ list: [(profile: Profile, route: Route, ech: String, port: Int)]) async -> Hit? {
        await withTaskGroup(of: Hit?.self) { g in
            for (i, e) in list.enumerated() {
                g.addTask {
                    if i > 0 { try? await Task.sleep(for: .seconds(1.5 * Double(i))) }
                    guard !Task.isCancelled, let ms = await latency(proxy: e.port) else { return nil }
                    return Hit(ip: e.profile.address, route: e.route, ms: ms)
                }
            }
            for await hit in g { if let hit { g.cancelAll(); return hit } }
            return nil
        }
    }
}

extension Route {
    /// Son dəfə işləyən yol birinci sınanır.
    static func last(_ id: UUID) -> Route { UserDefaults.standard.dictionary(forKey: "routes")?[id.uuidString].flatMap { ($0 as? String).flatMap(Route.init) } ?? .plain }
    func remember(_ id: UUID) {
        var all = UserDefaults.standard.dictionary(forKey: "routes") ?? [:]
        all[id.uuidString] = rawValue
        UserDefaults.standard.set(all, forKey: "routes")
    }
}
