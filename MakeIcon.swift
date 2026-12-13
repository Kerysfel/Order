import AppKit

func render(size: Int) throws -> Data {
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let rectangle = CGRect(x: 82, y: 82, width: 860, height: 860)
    let body = CGPath(roundedRect: rectangle, cornerWidth: 212, cornerHeight: 212, transform: nil)
    context.saveGState()
    context.addPath(body)
    context.clip()
    let lower = CGColor(srgbRed: 0.31, green: 0.51, blue: 0.85, alpha: 1)
    let upper = CGColor(srgbRed: 0.66, green: 0.79, blue: 1, alpha: 1)
    let gradient = CGGradient(colorsSpace: nil, colors: [lower, upper] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 100, y: 130), end: CGPoint(x: 850, y: 900),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
    context.addPath(body)
    context.setStrokeColor(CGColor(srgbRed: 0.20, green: 0.32, blue: 0.57, alpha: 0.48))
    context.setLineWidth(6)
    context.strokePath()
    context.translateBy(x: 512, y: 512)
    context.rotate(by: .pi / 16)
    context.setFillColor(CGColor(srgbRed: 0.08, green: 0.15, blue: 0.29, alpha: 1))
    for (width, y) in [(306, 75), (420, -25), (242, -125)] {
        let bar = CGPath(roundedRect: CGRect(x: -210, y: y, width: width, height: 52),
                         cornerWidth: 26, cornerHeight: 26, transform: nil)
        context.addPath(bar)
        context.fillPath()
    }
    guard let image = context.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return data
}

func length(_ size: Int) -> Data {
    var value = UInt32(size).bigEndian
    return withUnsafeBytes(of: &value) { Data($0) }
}

var entries = Data()
for (code, size) in [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128),
                     ("ic08", 256), ("ic09", 512), ("ic10", 1024)] {
    let png = try render(size: size)
    entries.append(contentsOf: code.utf8)
    entries.append(length(png.count + 8))
    entries.append(png)
}
var icon = Data("icns".utf8)
icon.append(length(entries.count + 8))
icon.append(entries)
try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
