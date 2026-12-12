import AppKit

let root = URL(fileURLWithPath: "App/Assets.xcassets")
let icons = root.appending(path: "AppIcon.appiconset")
try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
let info = #"{"info":{"author":"xcode","version":1}}"#
try info.write(to: root.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
let definition =
    #"{"images":[{"idiom":"universal","platform":"ios","size":"1024x1024","filename":"Icon.png"}],"info":{"author":"xcode","version":1}}"#
try definition.write(to: icons.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
let ctx = CGContext(
    data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
func color(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
}
NSGradient(starting: color(8, 17, 29), ending: color(33, 57, 74))!.draw(
    in: NSRect(x: 0, y: 0, width: 1024, height: 1024), angle: 75)
func stroke(_ points: [CGPoint], _ shade: NSColor) {
    let line = NSBezierPath()
    line.lineWidth = 104
    line.lineJoinStyle = .round
    line.lineCapStyle = .round
    line.move(to: points[0])
    for p in points.dropFirst() { line.line(to: p) }
    shade.setStroke()
    line.stroke()
}
stroke(
    [
        .init(x: 800, y: 596), .init(x: 800, y: 690), .init(x: 512, y: 850), .init(x: 222, y: 690),
        .init(x: 222, y: 355),
    ], color(255, 135, 70))
stroke(
    [
        .init(x: 224, y: 355), .init(x: 512, y: 188), .init(x: 800, y: 350), .init(x: 800, y: 435),
        .init(x: 516, y: 435),
    ], color(96, 224, 197))
stroke([.init(x: 425, y: 504), .init(x: 425, y: 580), .init(x: 514, y: 628)], color(242, 249, 255))
NSGraphicsContext.current = nil
let img = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try img.representation(using: .png, properties: [:])!.write(to: icons.appending(path: "Icon.png"))
