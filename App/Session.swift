import AppKit
import Foundation
import Network
import SwiftUI
import UserNotifications

struct Settings: Codable, Equatable {
    var mode = "proxy"
    var directText = ""
    var failover = true
    var connectOnLaunch = false
    var notify = true
    var tunnelMode: TunnelMode { TunnelMode(rawValue: mode) ?? .proxy }
}

/// Bağlantının bütün həyatı. Qoşulma, nəzarət və bərpa bir tapşırığın içindədir ki,
/// iki hissə eyni anda proksini və ya mühərriki dəyişməsin.
@MainActor
final class Session: ObservableObject {
    enum State: Equatable { case off, connecting, on, reconnecting, stopping }
    struct Sample: Identifiable, Equatable { let id: Int; var down: Double; var up: Double }
    struct LogLine: Identifiable, Equatable { let id: Int; let time: Date; let text: String }

    @Published private(set) var state: State = .off
    @Published private(set) var profiles: [Profile] = []
    @Published var selected: UUID? { didSet { defaults.set(selected?.uuidString, forKey: "selected") } }
    @Published private(set) var active: Profile?
    @Published private(set) var since: Date?
    @Published private(set) var samples: [Sample] = []
    @Published private(set) var total = Net.Counters()
    @Published private(set) var latency: Int?
    @Published private(set) var exit: Net.Exit?
    @Published private(set) var probes: [UUID: Int?] = [:]
    @Published private(set) var probing = false
    @Published private(set) var log: [LogLine] = []
    @Published var message: String?
    @Published var needsApproval = false
    @Published var settings: Settings { didSet { save(settings, "settings") } }

    private let defaults = UserDefaults.standard
    private let store: Bool
    private var loop: Task<Void, Never>?
    private let keys = Lookup()
    private var checkNow = false
    private var counter = 0
    private let path = NWPathMonitor()
    private var online = true
    private var observers: [NSObjectProtocol] = []

    /// `profiles` verilibsə (test) Keychain-ə toxunmur.
    init(profiles fixed: [Profile]? = nil) {
        store = fixed == nil
        settings = defaults.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        do { profiles = try fixed ?? ProfileStore.load() } catch { message = error.localizedDescription }
        let saved = defaults.string(forKey: "selected").flatMap(UUID.init(uuidString:))
        selected = profiles.contains { $0.id == saved } ? saved : profiles.first?.id
        LocalRunner.killLeftover()
        do { try SystemNetwork.restore() } catch { message = error.localizedDescription }
        path.pathUpdateHandler = { [weak self] p in
            let up = p.status == .satisfied
            Task { @MainActor in self?.online = up; self?.checkNow = true }
        }
        path.start(queue: .global(qos: .utility))
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkNow = true }
        })
    }

    // MARK: Qoşulma

    var isBusy: Bool { state != .off }

    func toggle() { state == .off ? connect() : Task { await disconnect() }.forget() }

    func connect() {
        guard state == .off, !profiles.isEmpty else { return }
        state = .connecting
        message = nil
        needsApproval = false
        if settings.notify { UNUserNotificationCenter.allowAlerts() }
        loop = Task { await run() }
    }

    func disconnect() async {
        guard let t = loop, state != .stopping else { return }
        state = .stopping
        t.cancel()
        await t.value
    }

    private func run() async {
        let mode = settings.tunnelMode
        let runner: Runner = mode == .proxy ? LocalRunner() : HelperRunner()
        var worked = false, wait = 2.0
        var failure: Error = AppError("Heç bir server cavab vermədi. Domen bloklana bilər.")
        while !Task.isCancelled {
            for p in candidates() where !Task.isCancelled {
                note("\(p.name): qoşulur")
                do {
                    try await bringUp(p, mode, runner)
                    worked = true; wait = 2
                    let reason = try await watch(runner, mode)
                    note("Bağlantı qırıldı: \(reason)")
                    failure = AppError(reason)
                    if settings.notify { UNUserNotificationCenter.alert("VPN qırıldı", "\(reason) Yenidən qoşulur.") }
                    state = .reconnecting
                    await tearDown(runner, keepProxy: mode == .proxy)
                    break
                } catch {
                    await tearDown(runner, keepProxy: worked && mode == .proxy)
                    if Task.isCancelled { break }
                    failure = error
                    note("\(p.name): \(error.localizedDescription)")
                    if error is HelperService.NeedsApproval { needsApproval = true; worked = false; break }
                }
            }
            // Heç vaxt qoşulmayıbsa sonsuz sınamırıq: istifadəçi səbəbi görməlidir.
            if Task.isCancelled || !worked { break }
            state = .reconnecting
            try? await Task.sleep(for: .seconds(wait))
            while !online, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            wait = min(wait * 2, 30)
        }
        await tearDown(runner, keepProxy: false)
        if !Task.isCancelled { message = failure.localizedDescription }
        loop = nil
        state = .off
    }

    private func candidates() -> [Profile] {
        let first = profiles.filter { $0.id == selected }
        return settings.failover ? first + profiles.filter { $0.id != selected } : first
    }

    private func bringUp(_ p: Profile, _ mode: TunnelMode, _ runner: Runner) async throws {
        guard let hit = try await Net.probe([p])[p.id] else { throw AppError("Server cavab vermir. Domen bloklana bilər.") }
        try Task.checkCancellation()
        if !hit.privateDNS { note("Şifrəli DNS cavab vermədi, ünvan adi DNS ilə tapıldı") }
        var target = p
        target.address = hit.ip
        if hit.route == .ech { try await keys.serve(.init(host: hit.ip, port: p.port)) }
        try await runner.start(target, route: hit.route, direct: XrayConfig.rules(from: settings.directText))
        if mode == .tunnel { try await offMain { try SystemNetwork.useDNS(["1.1.1.1", "8.8.8.8"]) } }
        guard let ms = await Net.latency(proxy: port(mode)) else {
            throw AppError("Server cavab vermir. Domen bloklana bilər.")
        }
        if mode == .proxy { try await offMain { try SystemNetwork.useProxy(port: Ports.proxy) } }
        try Task.checkCancellation()
        latency = ms
        active = p
        since = Date()
        samples = []; total = .init()
        checkNow = false
        state = .on
        note("\(p.name): qoşuldu, \(ms) ms\(hit.route.label)")
        Task { [weak self] in
            let e = await Net.exit(proxy: self?.port(mode))
            if self?.active == p { self?.exit = e }
        }
    }

    /// Bağlantı işlədikcə davam edir; qırılanda səbəbini qaytarır.
    private func watch(_ runner: Runner, _ mode: TunnelMode) async throws -> String {
        var last: Net.Counters?, tick = 0, misses = 0
        while true {
            try await Task.sleep(for: .seconds(1))
            tick += 1
            let s = await runner.poll()
            s.log.forEach(note)
            guard s.running else { return "Xray dayandı." }
            if let c = await Net.counters() {
                let l = last ?? c
                add(down: Double(max(0, c.down - l.down)), up: Double(max(0, c.up - l.up)))
                total = c; last = c
            }
            // Dəqiqədə bir, həmçinin şəbəkə dəyişəndə və yuxudan sonra yoxlanır.
            if checkNow || tick % 60 == 0 || (misses > 0 && tick % 5 == 0) {
                checkNow = false
                guard online else { continue }
                if let ms = await Net.latency(proxy: port(mode), timeout: 8) { latency = ms; misses = 0 } else { misses += 1 }
                if misses >= 2 { return "Server cavab vermir." }
            }
        }
    }

    /// Yenidən qoşularkən proksi yerində qalır: proqramlar o vaxt VPN-siz çıxmasın.
    private func tearDown(_ runner: Runner, keepProxy: Bool) async {
        if !keepProxy {
            do { try await offMain { try SystemNetwork.restore() } } catch { message = error.localizedDescription }
        }
        await runner.stop()
        keys.stop()
        active = nil; since = nil; latency = nil; exit = nil
    }

    private func port(_ m: TunnelMode) -> Int? { m == .proxy ? Ports.proxy : nil }

    private func add(down: Double, up: Double) {
        counter += 1
        samples.append(Sample(id: counter, down: down, up: up))
        if samples.count > 60 { samples.removeFirst(samples.count - 60) }
    }

    private func note(_ text: String) {
        counter += 1
        log.append(LogLine(id: counter, time: Date(), text: text))
        if log.count > 1000 { log.removeFirst(log.count - 1000) }
    }

    func clearLog() { log = [] }

    // MARK: Serverlər

    func probeAll() {
        guard !probing, !profiles.isEmpty else { return }
        probing = true
        Task {
            do {
                let r = try await Net.probe(profiles)
                probes = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, r[$0.id]?.ms) })
            } catch { message = error.localizedDescription }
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

    @discardableResult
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

    @discardableResult
    func moveAll(to domain: String) -> Bool {
        guard update(profiles.map { var p = $0; p.move(to: domain); return p }) else { return false }
        probes = [:]
        return true
    }

    private func update(_ list: [Profile]) -> Bool {
        do {
            if store { try ProfileStore.save(list) }
            profiles = list
            return true
        } catch { message = error.localizedDescription; return false }
    }

    private func save<T: Encodable>(_ v: T, _ key: String) { defaults.set(try? JSONEncoder().encode(v), forKey: key) }

    #if PREVIEW
    /// Yalnız ekran nümunələri üçün.
    func fake(_ s: State) {
        state = s
        guard s == .on else { return }
        active = profiles.first; since = Date().addingTimeInterval(-4325); latency = 84
        exit = .init(ip: "203.0.113.10", country: "DE"); total = .init(down: 486_300_000, up: 31_800_000)
        samples = (0..<60).map { i in
            let x = Double(i)
            return Sample(id: i, down: 900_000 * (1.2 + sin(x / 6)) + (i % 7 == 0 ? 700_000 : 0), up: 120_000 * (1.3 + cos(x / 5)))
        }
        probes = Dictionary(uniqueKeysWithValues: profiles.enumerated().map { ($1.id, $0 == 2 ? nil : 84 + $0 * 37) })
        ["Mac WS: qoşulur", "Mac WS: qoşuldu, 84 ms"].forEach(note)
    }
    #endif
}

extension Task { func forget() {} }

extension UNUserNotificationCenter {
    static func allowAlerts() { current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    static func alert(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body
        current().add(UNNotificationRequest(identifier: "drop", content: c, trigger: nil))
    }
}
