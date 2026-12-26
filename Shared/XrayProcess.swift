import Foundation

struct AppError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// Bir Xray prosesi. Konfiqurasiya stdin ilə verilir ki, sirlər diskə düşməsin.
final class XrayProcess {
    private let lock = NSLock()
    private var process: Process?
    private var lines: [String] = []
    private var rest = ""

    var isRunning: Bool { lock.withLock { process?.isRunning ?? false } }
    var pid: pid_t? { lock.withLock { process?.processIdentifier } }

    /// Yığılmış jurnal sətirlərini verir və təmizləyir.
    func drainLog() -> [String] { lock.withLock { defer { lines = [] }; return lines } }

    /// `ports` hamısı açılana qədər gözləyir.
    func start(binary: URL, config: Data, ports: [Int], redact: @escaping (String) -> String) throws {
        stop()
        guard FileManager.default.isExecutableFile(atPath: binary.path) else { throw AppError("Xray mühərriki tapılmadı.") }
        if let busy = ports.first(where: Self.isOpen) {
            throw AppError("\(busy) portunu başqa proqram tutub. Digər VPN tətbiqini bağlayın.")
        }
        let p = Process(), input = Pipe(), output = Pipe()
        p.executableURL = binary
        p.arguments = ["run", "-config", "stdin:"]
        p.standardInput = input
        p.standardOutput = output
        p.standardError = output
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { self?.append(String(decoding: d, as: UTF8.self), redact) }
        }
        try p.run()
        lock.withLock { process = p }
        try? input.fileHandleForWriting.write(contentsOf: config)
        try? input.fileHandleForWriting.close()
        for _ in 0..<80 {
            guard p.isRunning else { break }
            if ports.allSatisfy(Self.isOpen) {
                usleep(150_000)     // port açılandan sonra da çıxa bilər (məs. tunel qurulmadı)
                if p.isRunning { return }
                break
            }
            usleep(50_000)
        }
        usleep(50_000)
        let reason = lock.withLock { lines.last }
        stop()
        throw AppError("Xray işə düşmədi." + (reason.map { " \($0)" } ?? ""))
    }

    func stop() {
        guard let p = lock.withLock({ () -> Process? in defer { process = nil }; return process }), p.isRunning else { return }
        p.terminate()
        for _ in 0..<60 where p.isRunning { usleep(50_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        p.waitUntilExit()
    }

    private func append(_ text: String, _ redact: (String) -> String) {
        lock.withLock {
            var parts = (rest + text).components(separatedBy: "\n")
            rest = parts.removeLast()
            lines += parts.filter { !$0.isEmpty }.map(redact)
            if lines.count > 500 { lines.removeFirst(lines.count - 500) }
        }
    }

    static func isOpen(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var a = address(port)
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    static func freePort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var a = address(0), len = socklen_t(MemoryLayout<sockaddr_in>.size)
        return withUnsafeMutablePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                guard bind(fd, $0, len) == 0, getsockname(fd, $0, &len) == 0 else { return false }
                return true
            }
        } ? Int(UInt16(bigEndian: a.sin_port)) : nil
    }

    private static func address(_ port: Int) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = in_port_t(port).bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        return a
    }
}
