import CoreImage.CIFilterBuiltins
import SwiftUI

/// Boş ola bilən sahəni formada mətn kimi göstərir.
func ?? (b: Binding<String?>, empty: String) -> Binding<String> {
    Binding(get: { b.wrappedValue ?? empty }, set: { b.wrappedValue = $0.isEmpty ? nil : $0 })
}

extension Profile {
    /// Formada boş qalan sahələri doldurur, növə aid olmayanları silir.
    mutating func tidy() {
        if isReality { host = sni; path = "/"; mode = nil } else {
            publicKey = nil; shortId = nil
            if sni.isEmpty { sni = address }
            if host.isEmpty { host = sni }
        }
    }
}

enum QR {
    static func read(_ url: URL) -> String? { CIImage(contentsOf: url).flatMap(read) }
    static func read(_ image: CIImage) -> String? {
        let d = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let found = d?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
        return found.isEmpty ? nil : found.joined(separator: "\n")
    }
    private static func draw(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        guard let o = f.outputImage?.transformed(by: .init(scaleX: 8, y: 8)) else { return nil }
        return CIContext().createCGImage(o, from: o.extent)
    }
    #if os(macOS)
    static func read(_ image: NSImage) -> String? { image.tiffRepresentation.flatMap { CIImage(data: $0) }.flatMap(read) }
    static func make(_ text: String) -> NSImage? { draw(text).map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) } }
    #else
    static func make(_ text: String) -> UIImage? { draw(text).map { UIImage(cgImage: $0) } }
    #endif
}
