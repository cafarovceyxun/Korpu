import Engine
import Foundation
import NetworkExtension
import SwiftUI
import UserNotifications

/// Tətbiqin gördüyü vəziyyət. Bağlantını VPN genişlənməsi saxlayır: tətbiq bağlananda da işləyir.
@MainActor
final class Session: ObservableObject {
    enum State: Equatable { case off, connecting, on, reconnecting, stopping }
    struct Sample: Identifiable, Equatable { let id: Int; var down: Double; var up: Double }
    struct LogLine: Identifiable, Equatable, Decodable { let id: Int; let time: Int; let text: String }
    struct Exit: Equatable { var ip: String; var country: String }

    @Published private(set) var state: State = .off
    @Published private(set) var profiles: [Profile] = []
    @Published var selected: UUID? { didSet { Store.selected = selected } }
    @Published private(set) var active: Profile?
    @Published private(set) var since: Date?
    @Published private(set) var samples: [Sample] = []
    @Published private(set) var down: Int64 = 0
    @Published private(set) var up: Int64 = 0
    @Published private(set) var latency: Int?
    @Published private(set) var exit: Exit?
    @Published private(set) var probes: [UUID: Int?] = [:]
    @Published private(set) var probing = false
    @Published private(set) var log: [LogLine] = []
    @Published var message: String?
    @Published var settings: Settings { didSet { Store.settings = settings } }

    private var manager: NETunnelProviderManager?
    private var counter = 0
    private var fresh = false       // sayğacın əvvəlki qiyməti etibarlıdır
    private var observer: NSObjectProtocol?

    var isBusy: Bool { state != .off }

    init() {
        settings = Store.settings
        EngineRemember(Store.folder)
        do { profiles = try ProfileStore.load() } catch { message = error.localizedDescription }
        let saved = Store.selected
        selected = profiles.contains { $0.id == saved } ? saved : profiles.first?.id
        observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.sync() }
        }
        Task {
            manager = try? await NETunnelProviderManager.loadAllFromPreferences().first
            sync()
            if settings.connectOnLaunch { connect() }
        }
    }

    // MARK: Qoşulma

    func toggle() { state == .off ? connect() : disconnect() }

    func connect() {
        guard state == .off, !profiles.isEmpty else { return }
        state = .connecting
        message = nil
        log = []
        Task {
            if settings.notify { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            do { try await start() } catch {
                state = .off
                message = Self.explain(error)
            }
        }
    }

    func disconnect() {
        guard state != .stopping else { return }
        state = .stopping
        manager?.connection.stopVPNTunnel()
    }

    private func start() async throws {
        let m = manager ?? NETunnelProviderManager()
        let p = NETunnelProviderProtocol()
        p.providerBundleIdentifier = Bundle.main.bundleIdentifier! + ".tunnel"
        p.serverAddress = profiles.first { $0.id == selected }?.address ?? "Körpü"
        m.protocolConfiguration = p
        m.localizedDescription = "Körpü"
        m.isEnabled = true
        try await m.saveToPreferences()     // ilk dəfə sistem icazəsi burada soruşulur
        try await m.loadFromPreferences()
        manager = m
        try m.connection.startVPNTunnel()
    }

    private static func explain(_ error: Error) -> String {
        #if targetEnvironment(simulator)
        return "VPN simulyatorda işləmir, real iPhone lazımdır."
        #else
        if (error as? NEVPNError)?.code == .configurationReadWriteFailed { return "VPN icazəsi verilmədi. Yenidən «Qoş» basıb icazə verin." }
        return error.localizedDescription
        #endif
    }

    private func sync() {
        guard let s = manager?.connection.status else { return }
        let old = state
        switch s {
        case .connecting: state = .connecting
        case .connected: state = .on
        case .reasserting: state = .reconnecting
        case .disconnecting: state = .stopping
        default: state = .off
        }
        guard state == .off, old != .off else { return }
        clear()
        // Səbəb və jurnal genişlənmənin qoyub getdiyi son vəziyyətdədir.
        if let r = Store.last.flatMap({ try? JSONDecoder().decode(Report.self, from: $0) }) {
            if let l = r.log { log = l }
            if !r.message.isEmpty { message = r.message }
        }
    }

    private func clear() {
        active = nil; since = nil; latency = nil; exit = nil; samples = []; down = 0; up = 0; fresh = false
    }

    // MARK: Canlı məlumat

    private struct Report: Decodable {
        var state: String, message: String
        var active: String?, since: Int?, latency: Int?, ip: String?, country: String?, down: Int64?, up: Int64?, log: [LogLine]?
    }

    /// Ekran açıq olduqca saniyədə bir soruşur; `.task` ekran bağlananda onu dayandırır.
    func follow() async {
        fresh = false
        while !Task.isCancelled {
            if state == .on || state == .reconnecting || state == .connecting { await poll() } else { fresh = false }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func poll(_ text: String? = nil) async {
        guard let c = manager?.connection as? NETunnelProviderSession else { return }
        let data: Data? = await withCheckedContinuation { k in
            do { try c.sendProviderMessage(Data((text ?? "\(log.last?.id ?? 0)").utf8)) { k.resume(returning: $0) } }
            catch { k.resume(returning: nil) }
        }
        guard let r = data.flatMap({ try? JSONDecoder().decode(Report.self, from: $0) }), isBusy else { return }
        active = profiles.first { $0.id.uuidString == r.active }
        since = r.since.flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0)) : nil }
        latency = r.latency.flatMap { $0 > 0 ? $0 : nil }
        exit = r.ip.flatMap { $0.isEmpty ? nil : Exit(ip: $0, country: r.country ?? "") }
        let d = r.down ?? 0, u = r.up ?? 0
        if state == .on {
            counter += 1
            if fresh { samples.append(Sample(id: counter, down: Double(max(0, d - down)), up: Double(max(0, u - up)))) }
            if samples.count > 60 { samples.removeFirst(samples.count - 60) }
            fresh = true
        }
        down = d; up = u
        let seen = log.last?.id ?? 0
        log += (r.log ?? []).filter { $0.id > seen }
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    func clearLog() {
        let id = log.last?.id ?? 0
        log = []
        Store.last = nil
        guard isBusy else { return }
        Task { await poll("clear"); log.removeAll { $0.id <= id } }
    }

    // MARK: Serverlər

    /// VPN açıqkən tətbiqin öz sorğuları da tunelə düşür, ona görə yalnız ayrılanda ölçülür.
    func probeAll() {
        guard !probing, !isBusy, !profiles.isEmpty, let data = try? JSONEncoder().encode(profiles) else { return }
        probing = true
        Task {
            let json = await Task.detached { EngineProbe(String(decoding: data, as: UTF8.self)) }.value
            let r = (try? JSONDecoder().decode([String: Int].self, from: Data(json.utf8))) ?? [:]
            probes = Dictionary(uniqueKeysWithValues: profiles.map { p in (p.id, r[p.id.uuidString].flatMap { $0 < 0 ? nil : $0 }) })
            probing = false
        }
    }

    @discardableResult
    func importLinks(_ text: String) -> String {
        let (found, error) = Profile.parse(text)
        let new = found.filter { n in !profiles.contains { same($0, n) } }
        if !new.isEmpty, !update(profiles + new) { return message ?? "" }
        if selected == nil { selected = profiles.first?.id }
        if let error, found.isEmpty { return error.localizedDescription }
        if new.isEmpty { return "Bu server artıq siyahıdadır." }
        return new.count == 1 ? "«\(new[0].name)» əlavə olundu." : "\(new.count) server əlavə olundu."
    }

    private func same(_ a: Profile, _ b: Profile) -> Bool { var b = b; b.id = a.id; b.name = a.name; return a == b }

    func upsert(_ p: Profile) -> Bool {
        var list = profiles
        if let i = list.firstIndex(where: { $0.id == p.id }) { list[i] = p } else { list.append(p) }
        guard update(list) else { return false }
        probes[p.id] = nil
        if selected == nil { selected = p.id }
        return true
    }

    func remove(_ p: Profile) {
        guard update(profiles.filter { $0.id != p.id }) else { return }
        if selected == p.id { selected = profiles.first?.id }
    }

    func moveAll(to domain: String) -> Bool {
        guard update(profiles.map { var p = $0; p.move(to: domain); return p }) else { return false }
        probes = [:]
        return true
    }

    private func update(_ list: [Profile]) -> Bool {
        do { try ProfileStore.save(list); profiles = list; return true }
        catch { message = error.localizedDescription; return false }
    }

    #if DEBUG
    /// Yalnız simulyatorda ekranları görmək üçün: `-demo` arqumenti ilə açılır.
    func demo() {
        profiles = ["Evim": "ws", "Almaniya": "xhttp", "Ehtiyat": "ws"].sorted { $0.key > $1.key }.map {
            Profile(name: $0.key, address: "vpn.example.com", port: 443, userID: UUID().uuidString, network: $0.value, path: "/", host: "vpn.example.com", sni: "vpn.example.com")
        }
        selected = profiles[0].id; active = profiles[0]; state = .on
        since = Date().addingTimeInterval(-4325); latency = 84; exit = Exit(ip: "203.0.113.10", country: "DE")
        down = 486_300_000; up = 31_800_000
        samples = (0..<60).map { i in
            let x = Double(i)
            return Sample(id: i, down: 900_000 * (1.2 + sin(x / 6)) + (i % 7 == 0 ? 700_000 : 0), up: 120_000 * (1.3 + cos(x / 5)))
        }
        probes = [profiles[0].id: 84, profiles[1].id: 121]; probes.updateValue(nil, forKey: profiles[2].id)
        log = ["Evim: qoşulur", "Evim: qoşuldu"].enumerated().map { LogLine(id: $0 + 1, time: Int(Date().timeIntervalSince1970), text: $1) }
    }
    #endif
}
