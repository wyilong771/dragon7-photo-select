import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Draw an original icon from simple shapes at every macOS iconset size.
func drawIcon(size: Int, to url: URL) throws {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: size, height: size,
                              bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let background = CGPath(roundedRect: CGRect(x: 74, y: 74, width: 876, height: 876),
                            cornerWidth: 204, cornerHeight: 204, transform: nil)
    ctx.saveGState()
    ctx.addPath(background)
    ctx.clip()
    let colors = [
        CGColor(red: 0.15, green: 0.24, blue: 0.37, alpha: 1),
        CGColor(red: 0.06, green: 0.10, blue: 0.17, alpha: 1)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 240, y: 950),
                           end: CGPoint(x: 780, y: 74), options: [])
    ctx.restoreGState()

    // The overlapping frames represent a JPG and its paired RAW.
    func frame(_ rect: CGRect, color: CGColor, lineWidth: CGFloat) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(lineWidth)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 49, cornerHeight: 49, transform: nil))
        ctx.strokePath()
    }
    let blue = CGColor(red: 0.30, green: 0.66, blue: 0.95, alpha: 1)
    let softBlue = CGColor(red: 0.59, green: 0.80, blue: 1.0, alpha: 1)
    frame(CGRect(x: 228, y: 356, width: 422, height: 380), color: blue, lineWidth: 37)

    let front = CGRect(x: 355, y: 248, width: 435, height: 384)
    ctx.setFillColor(red: 0.10, green: 0.18, blue: 0.28, alpha: 1)
    ctx.addPath(CGPath(roundedRect: front, cornerWidth: 49, cornerHeight: 49, transform: nil))
    ctx.fillPath()
    frame(front, color: softBlue, lineWidth: 37)

    ctx.setStrokeColor(CGColor(red: 0.88, green: 0.96, blue: 1.0, alpha: 1))
    ctx.setLineWidth(48)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    // The numeral 7 connects the app icon to the project name.
    ctx.move(to: CGPoint(x: 480, y: 511))
    ctx.addLine(to: CGPoint(x: 669, y: 511))
    ctx.addLine(to: CGPoint(x: 534, y: 355))
    ctx.strokePath()

    guard let image = ctx.makeImage(),
          let destination = CGImageDestinationCreateWithURL(
              url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

guard CommandLine.arguments.count == 2 else { exit(2) }
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try drawIcon(size: size, to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try drawIcon(size: size * 2, to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
