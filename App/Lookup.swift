import Foundation

/// korpu-dns köməkçisi (Engine/cmd/korpu-dns): serverin ünvanını şifrəli DNS ilə, ECH açarını serverin özündən tapır.
final class Lookup {
    struct Place: Hashable { var host: String; var port: Int }
    struct Answer: Decodable { var ip: String; var ech: String; var `private`: Bool }

    static var binary = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/korpu-dns")
    private var server: Process?
    private var input: Pipe?

    static func find(_ p: Place) async -> Answer? { try? await offMain { try run(p, extra: []).answer } }

    /// Bağlantı açıq olduqca açarı Xray-ə verir və özü təzələyir.
    func serve(_ p: Place) async throws {
        stop()
        let r = try await offMain { try Self.run(p, extra: ["\(Ports.ech)"]) }
        server = r.process; input = r.input
    }

    func stop() {
        try? input?.fileHandleForWriting.close()    // köməkçi girişi bağlananda çıxır, tətbiq çökəndə də
        input = nil; server = nil
    }

    private static func run(_ p: Place, extra: [String]) throws -> (process: Process, input: Pipe, answer: Answer) {
        let t = Process(), input = Pipe(), output = Pipe()
        t.executableURL = binary
        t.arguments = [p.host, "\(p.port)"] + extra
        t.standardInput = input; t.standardOutput = output; t.standardError = FileHandle.nullDevice
        try t.run()
        guard let a = try? JSONDecoder().decode(Answer.self, from: output.fileHandleForReading.availableData) else {
            t.terminate()
            throw AppError("\(p.host) ünvanı tapılmadı.")
        }
        return (t, input, a)
    }
}
