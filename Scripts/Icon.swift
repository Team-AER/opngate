import AppKit

let root = URL(fileURLWithPath: "App/Assets.xcassets")
let icons = root.appending(path: "AppIcon.appiconset")
try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
let info = #"{"info":{"author":"xcode","version":1}}"#
try info.write(to: root.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
let definition = """
    {
      "images": [
        {"idiom":"universal","platform":"ios","size":"1024x1024","filename":"Icon.png"},
        {"idiom":"universal","platform":"ios","size":"1024x1024","filename":"Dark.png",
         "appearances":[{"appearance":"luminosity","value":"dark"}]},
        {"idiom":"universal","platform":"ios","size":"1024x1024","filename":"Tinted.png",
         "appearances":[{"appearance":"luminosity","value":"tinted"}]}
      ],
      "info":{"author":"xcode","version":1}
    }
    """
try definition.write(to: icons.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
// Circuit G. The open loop and terminal share a single continuous gradient.
func color(_ hex: Int) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255,
        alpha: 1)
}
func canvas(_ w: Int, _ h: Int) -> CGContext {
    CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}
func icon(night: Bool = false, tint: Bool = false) -> CGContext {
    let ctx = canvas(1024, 1024)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let rect = CGRect(x: 0, y: 0, width: 1024, height: 1024)
    let c0 = tint ? 0x070707 : (night ? 0x03070C : 0x08131F)
    let c1 = tint ? 0x242424 : (night ? 0x192735 : 0x253F59)
    NSGradient(starting: color(c0), ending: color(c1))!.draw(in: rect, angle: 78)
    let fg = color(tint ? 0xE0E0E0 : 0xFF792B)
    let fg2 = color(tint ? 0xE0E0E0 : 0xFFAA49)
    func paint(_ p: NSBezierPath) {
        ctx.saveGState()
        p.addClip()
        NSGradient(starting: fg, ending: fg2)!.draw(in: rect, angle: 78)
        ctx.restoreGState()
    }
    func stroke(_ p: NSBezierPath, _ width: CGFloat = 108) {
        ctx.saveGState()
        ctx.addPath(p.cgPath)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        NSGradient(starting: fg, ending: fg2)!.draw(in: rect, angle: 78)
        ctx.restoreGState()
    }
    let p = NSBezierPath()
    p.appendArc(withCenter: .init(x: 512, y: 512), radius: 302, startAngle: 40, endAngle: 360, clockwise: false)
    p.line(to: .init(x: 530, y: 512))
    stroke(p, 115)
    paint(NSBezierPath(ovalIn: .init(x: 431, y: 431, width: 162, height: 162)))
    NSGraphicsContext.current = nil
    return ctx
}
for variant in ["Icon", "Dark", "Tinted"] {
    let ctx = icon(night: variant == "Dark", tint: variant == "Tinted")
    let img = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try img.representation(using: .png, properties: [:])!.write(to: icons.appending(path: variant + ".png"))
    if variant == "Icon" {
        let mark = root.appending(path: "BrandMark.imageset/Mark.png")
        let thumb = CGContext(
            data: nil, width: 192, height: 192, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        thumb.interpolationQuality = .high
        thumb.draw(ctx.makeImage()!, in: CGRect(x: 0, y: 0, width: 192, height: 192))
        let output = NSBitmapImageRep(cgImage: thumb.makeImage()!)
        try output.representation(using: .png, properties: [:])!.write(to: mark)
    }
}
