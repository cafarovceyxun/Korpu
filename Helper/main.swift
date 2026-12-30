import Foundation
import Security

/// Root ilə işləyən kiçik xidmət: «Bütün trafik» rejimində tunel qurğusunu və marşrutları açır.
/// Launchd onu yalnız lazım olanda qaldırır; tətbiq bağlananda (və ya çökəndə) tunel də bağlanır.
final class Helper: NSObject, HelperProtocol, NSXPCListenerDelegate {
    private let queue = DispatchQueue(label: "korpu.helper")
    private let xray = XrayProcess()
    private var clients = 0
    private let dir = URL(fileURLWithPath: "/Library/Application Support/Korpu", isDirectory: true)

    func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        c.exportedObject = self
        queue.sync { clients += 1 }
        c.invalidationHandler = { [self] in
            queue.async { [self] in
                clients -= 1
                if clients == 0 { down(); exit(0) }
            }
        }
        c.resume()
        return true
    }

    func start(profile: Data, route: String, direct: [String], reply: @escaping (String?) -> Void) {
        queue.async { [self] in
            do {
                let p = try JSONDecoder().decode(Profile.self, from: profile)
                if let problem = p.problem { throw AppError(problem) }
                guard let route = Route(rawValue: route) else { throw AppError("Yol düzgün deyil.") }
                guard Profile.isIPv4(p.address) else { throw AppError("Server ünvanı IP olmalıdır.") }
                down()
                let binary = try trustedXray()
                try xray.start(binary: binary, config: XrayConfig.make(p, mode: .tunnel, route: route, direct: direct),
                               ports: [Ports.metrics], redact: p.redact)
                blockIPv6(true)
                reply(nil)
            } catch {
                down()
                reply(error.localizedDescription)
            }
        }
    }

    func stop(reply: @escaping () -> Void) { queue.async { [self] in down(); reply() } }

    func status(reply: @escaping (Bool, [String]) -> Void) {
        queue.async { [self] in reply(xray.isRunning, xray.drainLog()) }
    }

    func down() {
        xray.stop()
        blockIPv6(false)
    }

    /// Server yalnız IPv4 çıxışı verir. IPv6 tuneldən kənara sızmasın deyə rədd olunur,
    /// proqramlar dərhal IPv4-ə keçir.
    private func blockIPv6(_ on: Bool) {
        for net in ["2000::/3"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/sbin/route")
            p.arguments = on ? ["-n", "add", "-inet6", net, "::1", "-reject"] : ["-n", "delete", "-inet6", net, "::1", "-reject"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }

    /// Tətbiq qovluğunu istifadəçi dəyişə bilər, ona görə Xray root-a məxsus qovluğa köçürülür
    /// və imzası məhz işə salınacaq nüsxədə yoxlanır.
    private func trustedXray() throws -> URL {
        let fm = FileManager.default
        let source = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("xray")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: dir.path)
        let target = dir.appendingPathComponent("xray")
        try? fm.removeItem(at: target)
        try Data(contentsOf: source).write(to: target)
        try fm.setAttributes([.posixPermissions: 0o755, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: target.path)
        var code: SecStaticCode?, req: SecRequirement?
        guard SecStaticCodeCreateWithPath(target as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(HelperInfo.requirement("com.cafarovceyxun.korpu.xray") as CFString, [], &req) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), req) == errSecSuccess
        else {
            try? fm.removeItem(at: target)
            throw AppError("Xray mühərrikinin imzası düzgün deyil.")
        }
        return target
    }
}

let helper = Helper()
helper.down()       // əvvəlki işləmədən qalan marşrut varsa təmizlə
let listener = NSXPCListener(machServiceName: HelperInfo.service)
listener.setConnectionCodeSigningRequirement(HelperInfo.requirement("com.cafarovceyxun.korpu"))
listener.delegate = helper
listener.resume()
RunLoop.main.run()
