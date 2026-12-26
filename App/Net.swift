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

    /// Tunel qurulandan sonra ad sorğusu tunelin özünə düşərdi, ona görə ünvan əvvəlcədən tapılır.
    static func resolve(_ host: String) async throws -> String {
        if Profile.isIPv4(host) { return host }
        return try await offMain {
            var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_STREAM
            guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { throw AppError("\(host) ünvanı tapılmadı.") }
            defer { freeaddrinfo(list) }
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var a = first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            inet_ntop(AF_INET, &a, &buf, socklen_t(buf.count))
            return String(cString: buf)
        }
    }

    /// Hər serveri ayrıca yoxlayır: hamısı bir müvəqqəti Xray prosesində, öz portunda.
    static func probe(_ profiles: [Profile]) async throws -> [UUID: Int] {
        let list = profiles.compactMap { p in XrayProcess.freePort().map { (profile: p, port: $0) } }
        let config = try XrayConfig.probe(list)
        let xray = XrayProcess()
        try await offMain { try xray.start(binary: LocalRunner.binary, config: config, ports: list.map(\.port), redact: { $0 }) }
        let out = await withTaskGroup(of: (UUID, Int?).self) { g in
            for e in list { g.addTask { (e.profile.id, await latency(proxy: e.port)) } }
            var r: [UUID: Int] = [:]
            for await (id, ms) in g { r[id] = ms }
            return r
        }
        try? await offMain { xray.stop() }
        return out
    }
}
