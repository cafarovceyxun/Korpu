import Foundation

enum Ports {
    static let proxy = 10818
    static let metrics = 10819
    static let ech = 10820
}

/// Serverə gedən yol: adi, domeni şifrələyən (ECH) və TLS salamlaşmasını parçalayan. Məntiqi Engine/race.go ilə eynidir.
enum Route: String, CaseIterable {
    case plain, ech, fragment
    var label: String { switch self { case .plain: ""; case .ech: " (domen gizlidir, ECH)"; case .fragment: " (parçalama ilə)" } }
}

enum XrayConfig {
    enum Mode { case proxy, tunnel }

    static let privateRanges = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16",
                                "224.0.0.0/4", "255.255.255.255/32", "::1/128", "fc00::/7", "fe80::/10", "ff00::/8"]

    static func make(_ p: Profile, mode: Mode, route: Route = .plain, direct: [String]) throws -> Data {
        // Yalnız marşrut seçimi üçün domeni oxuyur, ünvanın özünü dəyişmir.
        let sniffing: [String: Any] = ["enabled": true, "destOverride": ["http", "tls", "quic"], "routeOnly": true]
        var rules: [[String: Any]] = [["type": "field", "outboundTag": "direct", "ip": privateRanges]]
        let domains = direct.filter(isValidRule).map { "domain:\($0)" }
        if !domains.isEmpty { rules.append(["type": "field", "outboundTag": "direct", "domain": domains]) }

        let inbound: [String: Any]
        switch mode {
        case .proxy:
            // "mixed" eyni portda həm HTTP, həm SOCKS qəbul edir; yalnız bu Mac-dən əlçatandır.
            inbound = ["tag": "in", "listen": "127.0.0.1", "port": Ports.proxy, "protocol": "mixed",
                       "settings": ["udp": true, "ip": "127.0.0.1"], "sniffing": sniffing]
        case .tunnel:
            // autoSystemRoutingTable marşrutları özü qurub silir; Xray-in öz bağlantıları fiziki şəbəkəyə bağlanır.
            inbound = ["tag": "in", "port": 0, "protocol": "tun",
                       "settings": ["mtu": 1500, "autoSystemRoutingTable": ["0.0.0.0/0"], "autoOutboundsInterface": "auto"],
                       "sniffing": sniffing]
            // QUIC TCP tunelinin içində çox yavaşdır; bağlananda brauzerlər özü TCP-yə keçir.
            rules.append(["type": "field", "outboundTag": "block", "network": "udp", "port": "443"])
        }
        return try JSONSerialization.data(withJSONObject: [
            "log": ["loglevel": "warning", "access": "none"],
            "stats": [String: Any](),
            "policy": ["system": ["statsOutboundUplink": true, "statsOutboundDownlink": true]],
            "metrics": ["tag": "metrics", "listen": "127.0.0.1:\(Ports.metrics)"],
            "inbounds": [inbound],
            "outbounds": [outbound(p, tag: "vpn", route: route,
                                   // Açar korpu-dns köməkçisindən alınır ki, Xray onu özü təzələsin.
                                   ech: "\(p.sni)+h2c://127.0.0.1:\(Ports.ech)/dns-query"),
                          ["tag": "direct", "protocol": "freedom"],
                          ["tag": "block", "protocol": "blackhole"]],
            "routing": ["domainStrategy": "AsIs", "rules": rules],
        ] as [String: Any])
    }

    /// Gecikmə testi: hər serverin hər yolu öz lokal portunda, hamısı bir prosesdə. `ech` açarın özüdür (base64).
    static func probe(_ list: [(profile: Profile, route: Route, ech: String, port: Int)]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "log": ["loglevel": "none"],
            "inbounds": list.enumerated().map { i, e in
                ["tag": "in\(i)", "listen": "127.0.0.1", "port": e.port, "protocol": "mixed"] as [String: Any] },
            "outbounds": list.enumerated().map { i, e in outbound(e.profile, tag: "out\(i)", route: e.route, ech: e.ech) },
            "routing": ["rules": list.indices.map { ["type": "field", "inboundTag": ["in\($0)"], "outboundTag": "out\($0)"] as [String: Any] }],
        ] as [String: Any])
    }

    private static func outbound(_ p: Profile, tag: String, route: Route, ech: String) -> [String: Any] {
        if p.isReality {
            return ["tag": tag, "protocol": "vless",
                    "streamSettings": ["network": "raw", "security": "reality",
                                       "realitySettings": ["serverName": p.sni, "fingerprint": p.fingerprint ?? "chrome", "publicKey": p.publicKey ?? "",
                                                           "shortId": p.shortId ?? "", "spiderX": "/"]] as [String: Any],
                    "settings": ["vnext": [["address": p.address, "port": p.port,
                                            "users": [["id": p.userID, "encryption": "none", "flow": Profile.vision]]] as [String: Any]]]]
        }
        var tls: [String: Any] = ["serverName": p.sni]
        if let f = p.fingerprint { tls["fingerprint"] = f }
        if route == .ech {
            tls["fingerprint"] = nil    // Safari kimi görünüşlər ECH-lə uyğun gəlmir, defolt Chrome-dur
            tls["echConfigList"] = ech
        }
        var stream: [String: Any] = ["network": p.network, "security": "tls", "tlsSettings": tls]
        var s: [String: Any] = ["path": p.path, "host": p.host]
        if p.network == "ws" { stream["wsSettings"] = s } else {
            if let m = p.mode { s["mode"] = m }
            stream["xhttpSettings"] = s
        }
        if route == .fragment {
            // Hissə domendən qısadır ki, ad heç vaxt bir parçada bütöv qalmasın.
            let size = max(1, min(15, p.sni.count - 1))
            stream["finalmask"] = ["tcp": [["type": "fragment", "settings": ["packets": "tlshello", "length": "\(max(1, size / 3))-\(size)", "delay": "0-1"]] as [String: Any]]]
        }
        return ["tag": tag, "protocol": "vless",
                "settings": ["vnext": [["address": p.address, "port": p.port,
                                        "users": [["id": p.userID, "encryption": "none"]]] as [String: Any]]],
                "streamSettings": stream]
    }

    /// "bank.az" və ya bütöv zona üçün "az".
    static func isValidRule(_ s: String) -> Bool {
        s.range(of: #"^([a-z0-9-]+\.)*[a-z0-9-]{2,}$"#, options: .regularExpression) != nil
    }

    static func rules(from text: String) -> [String] {
        text.lowercased().split { $0.isWhitespace || $0 == "," }.map { w in
            var s = String(w)
            if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
            s = String(s.prefix { $0 != "/" && $0 != ":" })
            while s.hasPrefix("*") || s.hasPrefix(".") { s.removeFirst() }
            return s.hasPrefix("www.") ? String(s.dropFirst(4)) : s
        }.filter(isValidRule)
    }
}
