import Foundation
import ServiceManagement

enum TunnelMode: String, CaseIterable, Identifiable {
    case proxy, tunnel
    var id: String { rawValue }
}

/// Xray-i ya adi istifadəçi prosesi (proksi), ya da root xidməti (bütün trafik) kimi işlədir.
protocol Runner: AnyObject {
    func start(_ p: Profile, route: Route, direct: [String]) async throws
    func stop() async
    /// İşləyirmi və son sorğudan bəri yığılan jurnal.
    func poll() async -> (running: Bool, log: [String])
}

func offMain<T>(_ body: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { c in
        DispatchQueue.global(qos: .userInitiated).async { c.resume(with: Result(catching: body)) }
    }
}

final class LocalRunner: Runner {
    static var binary = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/xray")
    private static let pidFile: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Korpu")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("xray.pid")
    }()
    private let xray = XrayProcess()

    func start(_ p: Profile, route: Route, direct: [String]) async throws {
        let config = try XrayConfig.make(p, mode: .proxy, route: route, direct: direct)
        try await offMain { [xray] in
            Self.killLeftover()
            try xray.start(binary: Self.binary, config: config, ports: [Ports.proxy, Ports.metrics], redact: p.redact)
            if let pid = xray.pid { try? String(pid).write(to: Self.pidFile, atomically: true, encoding: .utf8) }
        }
    }

    func stop() async {
        try? await offMain { [xray] in xray.stop(); try? FileManager.default.removeItem(at: Self.pidFile) }
    }

    func poll() async -> (running: Bool, log: [String]) { (xray.isRunning, xray.drainLog()) }

    /// Tətbiq çöksə Xray tək qala bilər. PID başqa proqrama keçə bilər, ona görə yolu da tutuşdururuq.
    static func killLeftover() {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8), let pid = pid_t(text), pid > 1 else { return }
        var buf = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0, String(cString: buf).hasSuffix("/Contents/MacOS/xray") {
            kill(pid, SIGTERM)
            for _ in 0..<40 where kill(pid, 0) == 0 { usleep(50_000) }
        }
        try? FileManager.default.removeItem(at: pidFile)
    }
}

/// Sistem xidmətinin quraşdırılması. İcazəni istifadəçi Sistem Ayarlarında özü verir.
enum HelperService {
    static var service: SMAppService { .daemon(plistName: HelperInfo.plist) }
    static var isReady: Bool { service.status == .enabled }

    static func ensure() throws {
        if signingTeam.isEmpty { throw AppError("«Bütün trafik» rejimi Apple sertifikatı ilə imzalanmış qurma tələb edir.") }
        if isReady { return }
        do { try service.register() } catch where service.status == .requiresApproval {}
        if !isReady { throw NeedsApproval() }
    }

    /// Tətbiqin imza növü dəyişəndə (məs. DMG-dən öz qurmanıza keçid) launchd xidməti köhnə qeydiyyatla işə sala bilmir.
    static func renew() async throws {
        try? await service.unregister()
        try await Task.sleep(for: .seconds(1))     // dərhal qeydiyyat bəzən rədd olunur
        try ensure()
    }

    struct NeedsApproval: LocalizedError {
        var errorDescription: String? { "«Bütün trafik» rejimi üçün Sistem Ayarlarında Körpü-yə bir dəfə icazə verin." }
    }
}

final class HelperRunner: Runner {
    /// `Korpu --check-service`: VPN-i qoşmadan yalnız sistem xidmətini yoxlayır, lazım gəlsə təmir edir.
    static func check() async -> Bool {
        let r = HelperRunner()
        do {
            try HelperService.ensure()
            let ok = try await r.open { print($0) }
            await r.stop()
            print(ok ? "xidmət işləyir" : "xidmət açılmadı")
            return ok
        } catch { print(error.localizedDescription); return false }
    }


    private var connection: NSXPCConnection?

    func start(_ p: Profile, route: Route, direct: [String]) async throws {
        try HelperService.ensure()
        let data = try JSONEncoder().encode(p)
        guard try await open() else { throw AppError("Sistem xidməti açılmır. Mac-i yenidən başladıb bir də yoxlayın.") }
        let failure: String? = await call("Sistem xidməti cavab vermir. Yenidən «Qoş» basın.", timeout: 20) { $0.start(profile: data, route: route.rawValue, direct: direct, reply: $1) }
        if let failure { await stop(); throw AppError(failure) }
    }

    /// Xidmətə qoşulur, cavab vermirsə qeydiyyatını təzələyir. macOS başqa imzaya bağlı köhnə qeydiyyatı uğursuz açılışdan
    /// yalnız 10 saniyə sonra ləğv edir; ondan tez təzələmək köhnə imzanı geri yazır, ona görə ikinci cəhd gözləyir.
    func open(_ log: (String) -> Void = { _ in }) async throws -> Bool {
        for attempt in 0..<3 {
            if attempt > 0 {
                if attempt > 1 { try await Task.sleep(for: .seconds(12)) }
                log("qeydiyyat təzələnir (\(attempt))")
                try await HelperService.renew()
            }
            connect()
            if await call(false, timeout: 6, { h, done in h.status { _, _ in done(true) } }) { return true }
            log("cavab yoxdur")
            connection?.invalidate()
            connection = nil
        }
        return false
    }

    private func connect() {
        let c = NSXPCConnection(machServiceName: HelperInfo.service, options: .privileged)
        c.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        c.setCodeSigningRequirement(HelperInfo.requirement(HelperInfo.service))
        c.resume()
        connection = c
    }

    func stop() async {
        guard let c = connection else { return }
        let _: Bool = await call(false) { h, done in h.stop { done(true) } }
        c.invalidate()
        connection = nil
    }

    func poll() async -> (running: Bool, log: [String]) {
        await call((false, [])) { h, done in h.status { done(($0, $1)) } }
    }

    /// Launchd xidməti işə sala bilməsə (məs. tətbiqin imzası dəyişib) nə cavab, nə xəta gəlir,
    /// ona görə vaxt həddi var. Davam hər halda yalnız bir dəfə işləyir.
    private func call<T>(_ fallback: T, timeout: Double = 5, _ body: (HelperProtocol, @escaping (T) -> Void) -> Void) async -> T {
        guard let c = connection else { return fallback }
        return await withCheckedContinuation { k in
            let once = Once { k.resume(returning: $0 as T) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.fire(fallback) }
            guard let h = c.remoteObjectProxyWithErrorHandler({ _ in once.fire(fallback) }) as? HelperProtocol
            else { once.fire(fallback); return }
            body(h) { once.fire($0) }
        }
    }

    private final class Once<T> {
        private let lock = NSLock()
        private var action: ((T) -> Void)?
        init(_ a: @escaping (T) -> Void) { action = a }
        func fire(_ v: T) { lock.withLock { () -> ((T) -> Void)? in defer { action = nil }; return action }?(v) }
    }
}
