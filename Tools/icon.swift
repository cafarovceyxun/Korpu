import AppKit
// Körpü tağı: build zamanı bütün ikon ölçülərini çəkir.
//   icon <qovluq.iconset>      macOS ölçüləri
//   icon --ios <fayl.png>      iOS üçün tək 1024 px (küncləri sistem özü kəsir)
let ios = CommandLine.arguments[1] == "--ios"
let dir = CommandLine.arguments[ios ? 2 : 1]
func color(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
for (name, px) in ios ? [("", 1024)] : [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: ios ? 3 : 4, hasAlpha: !ios, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.scaleBy(x: Double(px) / 1024, y: Double(px) / 1024)
    if !ios { c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)); c.clip() }
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [color(0.05, 0.36, 0.40), color(0.02, 0.17, 0.24)] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let a = CGPoint(x: 220, y: 400), b = CGPoint(x: 804, y: 400), k = CGPoint(x: 512, y: 960)
    func q(_ t: Double) -> CGPoint { let u = 1 - t; return CGPoint(x: u*u*a.x + 2*u*t*k.x + t*t*b.x, y: u*u*a.y + 2*u*t*k.y + t*t*b.y) }
    c.setLineCap(.round)
    c.setStrokeColor(color(0.31, 0.80, 0.73)); c.setLineWidth(px < 64 ? 40 : 20)
    for i in 1..<(px < 64 ? 4 : 8) { let p = q(Double(i) / (px < 64 ? 4 : 8)); c.move(to: p); c.addLine(to: CGPoint(x: p.x, y: 400)) }
    c.strokePath()
    c.setStrokeColor(color(1, 1, 1)); c.setLineWidth(px < 64 ? 70 : 52)
    c.move(to: a); c.addQuadCurve(to: b, control: k); c.move(to: CGPoint(x: 170, y: 400)); c.addLine(to: CGPoint(x: 854, y: 400)); c.strokePath()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ios ? dir : "\(dir)/icon_\(name).png"))
}
