import AppKit

var failed = 0
func expect(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { failed += 1 } }
func rejects(_ link: String, _ what: String) { expect((try? Profile(link: link)) == nil, what) }

let id = "11111111-2222-4333-8444-555555555555"
let ws = try Profile(link: " vless://\(id)@cdn.example.com:443?encryption=none&security=tls&type=ws&sni=cdn.example.com&host=cdn.example.com&path=%2Fabc%2Fd#Mac%20WS\n")
expect(ws.path == "/abc/d" && ws.name == "Mac WS" && ws.network == "ws" && ws.port == 443, "ws linki")
var x = try Profile(link: "vless://\(id)@cdn.example.com:443?security=tls&type=xhttp&path=%2Fq&mode=auto")
expect(x.sni == "cdn.example.com" && x.host == x.sni && x.mode == "auto" && x.name == "XHTTP", "xhttp defoltları")
x.move(to: "media.example.com")
expect([x.address, x.sni, x.host].allSatisfy { $0 == "media.example.com" }, "domen dəyişmə üç sahəni birlikdə dəyişir")
rejects("https://example.com", "başqa sxem")
rejects("vless://səhv@example.com:443?security=tls&type=ws", "səhv UUID")
rejects("vless://\(id)@example.com?security=tls&type=ws", "portsuz link")
rejects("vless://\(id)@example.com:443?type=ws", "tls olmayan link")
rejects("vless://\(id)@example.com:443?security=tls&type=grpc", "dəstəklənməyən tip")

let key = String(repeating: "A", count: 43)
let re = try Profile(link: "vless://\(id)@203.0.113.7:443?security=reality&type=tcp&flow=xtls-rprx-vision&sni=site.example.com&fp=chrome&pbk=\(key)&sid=0a1b#Birbaşa")
var reBack = try Profile(link: re.link); reBack.id = re.id
var reMoved = re; reMoved.move(to: "media.example.com")
expect(re.isReality && re.shortId == "0a1b" && reBack == re && reMoved == re, "reality linki itkisizdir, domen dəyişmə ona toxunmur")
rejects("vless://\(id)@203.0.113.7:443?security=reality&type=tcp&sni=a.example.com&pbk=\(key)", "flow-suz reality")
rejects("vless://\(id)@203.0.113.7:443?security=reality&type=tcp&flow=xtls-rprx-vision&sni=a.example.com&pbk=qisa", "səhv reality açarı")
expect(Route.order(ws).first == .ech && Route.order(re) == [.plain], "ECH birinci yoldur, reality-də yalnız adi yol")

var odd = ws; odd.name = "Ev & iş + ə"; odd.path = "/a b?ed=1&x=+"; odd.fingerprint = "chrome"
var back = try Profile(link: odd.link); back.id = odd.id
expect(back == odd, "link → profil → link itkisizdir")
let many = Profile.parse("\(ws.link)\n\n\(x.link)\nzibil")
expect(many.profiles.count == 2 && many.error != nil, "bir neçə link, səhv sətir qalanını pozmur")
let qr = QR.make(ws.link).flatMap(QR.read)
expect(qr == ws.link, "QR yazılıb oxunur")
expect(ws.problem == nil && Profile.blank.problem != nil, "forma yoxlaması")
let r = ws.redact("dial wss://cdn/abc/d user \(id.uppercased()) failed")
expect(!r.contains("abc/d") && !r.lowercased().contains(id), "jurnalda sirr qalmır")
expect(XrayConfig.rules(from: "https://www.bank.az/giris, *.gov.az\naz x!y") == ["bank.az", "gov.az", "az"], "VPN-siz saytlar siyahısı")

let services = SystemNetwork.parseServices("""
An asterisk (*) denotes that a network service is disabled.
(1) Thunderbolt Bridge
(Hardware Port: Thunderbolt Bridge, Device: bridge0)
(*) USB LAN
(Hardware Port: USB LAN, Device: en7)
(2) Wi-Fi
(Hardware Port: Wi-Fi, Device: en0)
(3) V2BOX
(Hardware Port: hossin.asaadi.V2Box, Device: )
""")
expect(services == ["Thunderbolt Bridge", "Wi-Fi"], "şəbəkə siyahısı: söndürülmüş və VPN sətirləri yox")
expect(Net.parseTrace("fl=1\nip=1.2.3.4\nloc=DE\n") == .init(ip: "1.2.3.4", country: "DE"), "çıxış IP-si")
expect(Net.parseCounters(Data(#"{"stats":{"outbound":{"vpn":{"uplink":5,"downlink":7}}}}"#.utf8)) == .init(down: 7, up: 5), "trafik sayğacı")
expect(Fmt.bytes(1_234_000) == "1,2 MB" && Fmt.duration(4325) == "1:12:05", "rəqəm formatı")

// Konfiqurasiyaları Xray-in özü qəbul edirmi
func accepts(_ d: Data) throws -> Bool {
    let t = Process(), input = Pipe()
    t.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
    t.arguments = ["run", "-test", "-config", "stdin:"]
    t.standardInput = input; t.standardOutput = FileHandle.nullDevice; t.standardError = FileHandle.nullDevice
    try t.run()
    try input.fileHandleForWriting.write(contentsOf: d); try input.fileHandleForWriting.close()
    t.waitUntilExit()
    return t.terminationStatus == 0
}
let keys = Process(), keyOut = Pipe()
keys.executableURL = URL(fileURLWithPath: CommandLine.arguments[1]); keys.arguments = ["x25519"]; keys.standardOutput = keyOut
try keys.run()
let pair = String(decoding: keyOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map { String($0.split(separator: " ").last!) }
var real = re; real.publicKey = pair[1]
for p in [ws, x, real] {
    expect(try accepts(XrayConfig.make(p, mode: .proxy, direct: ["az"])), "xray: \(p.network), proksi")
    expect(try accepts(XrayConfig.make(p, mode: .tunnel, direct: ["az"])), "xray: \(p.network), bütün trafik")
}
for route in Route.allCases {
    expect(try accepts(XrayConfig.make(ws, mode: .tunnel, route: route, direct: [])), "xray: \(route.rawValue) yolu")
}
expect(try accepts(XrayConfig.probe(Route.allCases.enumerated().map { ($1 == .plain ? ws : x, $1, "AEX+DQBBJAAgACC8PuljraCJymQwmO0C95IFO8qzJcxiyEBsrMW0hXJ7WQAEAAEAAQASY2xvdWRmbGFyZS1lY2guY29tAAA=", 10901 + $0) })), "xray: gecikmə testi")
exit(failed == 0 ? 0 : 1)
