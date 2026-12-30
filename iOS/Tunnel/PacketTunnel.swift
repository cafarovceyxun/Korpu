import Engine
import Network
import NetworkExtension
import UserNotifications

/// VPN genişlənməsi. Bütün məntiq ortaq mühərrikdədir (Engine/); bura yalnız sistemlə əlaqədir.
final class PacketTunnel: NEPacketTunnelProvider, EngineListenerProtocol {
    private let lock = NSLock()
    private var starting: ((Error?) -> Void)?
    private var stopping = false
    private let path = NWPathMonitor()
    private var network: String?

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        lock.withLock { starting = completionHandler; stopping = false }
        Store.last = nil
        EngineRemember(Store.folder)
        do {
            let request = try Store.request()
            var error: NSError?
            guard EngineStart(request, self, &error) else { throw error ?? AppError("Mühərrik işə düşmədi.") as NSError }
        } catch {
            Store.last = try? JSONSerialization.data(withJSONObject: ["state": "off", "message": error.localizedDescription])
            finish(error)
            return
        }
        path.pathUpdateHandler = { [weak self] in self?.moved($0) }
        path.start(queue: .global(qos: .utility))
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        lock.withLock { stopping = true }
        path.cancel()
        DispatchQueue.global().async { EngineStop(); completionHandler() }
    }

    override func wake() { EngineCheck() }

    /// Tətbiq vəziyyəti soruşur: mətn son görülən jurnal sətrinin nömrəsidir.
    override func handleAppMessage(_ message: Data, completionHandler: ((Data?) -> Void)?) {
        let text = String(decoding: message, as: UTF8.self)
        if text == "clear" { EngineClearLog() }
        completionHandler?(Data(EngineStatus(Int64(text) ?? 0).utf8))
    }

    /// Yalnız əsas şəbəkə doğrudan dəyişəndə yenidən qoşulur.
    private func moved(_ p: Network.NWPath) {
        let online = p.status == .satisfied
        EngineSetOnline(online)
        guard online, let i = p.availableInterfaces.first(where: { $0.type != .other && $0.type != .loopback }) else { return }
        let gateway = p.gateways.first { if case .hostPort(.ipv4, _) = $0 { true } else { false } }
        let now = "\(i.name) \(gateway.map { "\($0)" } ?? "")"
        if let network, network != now { EngineNetworkChanged() }
        network = now
    }

    private func finish(_ error: Error?) {
        lock.withLock { defer { starting = nil }; return starting }?(error)
    }

    // MARK: Mühərrikdən gələn xəbərlər

    func changed(_ state: String?, message: String?) {
        let message = message ?? ""
        switch state {
        case "on":
            reasserting = false
            finish(nil)
        case "reconnecting":
            reasserting = true
            if !message.isEmpty, Store.settings.notify { notify(message) }
        case "off":
            Store.last = Data(EngineStatus(0).utf8)
            let (pending, stopped) = lock.withLock { (starting != nil, stopping) }
            let error = AppError(message.isEmpty ? "VPN dayandırıldı." : message)
            if pending { finish(error) } else if !stopped { cancelTunnelWithError(error) }
        default: break
        }
    }

    func openTunnel() -> Int {
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        s.mtu = NSNumber(value: EngineMTU)
        let v4 = NEIPv4Settings(addresses: ["198.18.0.1"], subnetMasks: ["255.255.255.252"])
        v4.includedRoutes = [.default()]
        // Ev şəbəkəsi (printer, televizor) birbaşa qalır.
        v4.excludedRoutes = [("10.0.0.0", "255.0.0.0"), ("172.16.0.0", "255.240.0.0"), ("192.168.0.0", "255.255.0.0")]
            .map { NEIPv4Route(destinationAddress: $0.0, subnetMask: $0.1) }
        s.ipv4Settings = v4
        // Server yalnız IPv4 çıxışı verir: IPv6 da tunelə girir ki, kənara sızmasın, orada bağlanır.
        let v6 = NEIPv6Settings(addresses: ["fd00:6b6f:7270:75::1"], networkPrefixLengths: [126])
        v6.includedRoutes = [.default()]
        s.ipv6Settings = v6
        let dns = NEDNSSettings(servers: [EngineDNS1, EngineDNS2])
        dns.matchDomains = [""]
        s.dnsSettings = dns

        let done = DispatchSemaphore(value: 0)
        var failed = false
        setTunnelNetworkSettings(s) { failed = $0 != nil; done.signal() }
        guard done.wait(timeout: .now() + 15) == .success, !failed else { return -1 }
        return Self.descriptor()
    }

    /// Sistem tunelin deskriptorunu birbaşa vermir; prosesdəki yeganə utun soketi odur.
    private static func descriptor() -> Int {
        var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        for fd: Int32 in 0...1024 {
            var len = socklen_t(name.count)
            if getsockopt(fd, 2 /* SYSPROTO_CONTROL */, 2 /* UTUN_OPT_IFNAME */, &name, &len) == 0, String(cString: name).hasPrefix("utun") {
                return Int(fd)
            }
        }
        return -1
    }

    private func notify(_ reason: String) {
        let c = UNMutableNotificationContent()
        c.title = "VPN qırıldı"; c.body = "\(reason) Yenidən qoşulur."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "drop", content: c, trigger: nil))
    }
}
