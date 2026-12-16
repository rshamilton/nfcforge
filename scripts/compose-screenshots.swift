// Composes App Store screenshots (run from the repo root:
//   swift scripts/compose-screenshots.swift scripts/screenshots.json Screenshots/final)
// Raw shots come from the Simulator; debug builds launched with -demoData -demoRead
// -demoBatch show sample content (see FreeNFC/App/DemoData.swift).
// Each image is a caption on a colored background above a framed device screenshot.
// spec.json: [{"input": "raw/01.png", "output": "01-read.png", "title": "...", "subtitle": "...", "dark": false}]
import AppKit
import CoreText
import Foundation

let canvas = CGSize(width: 1320, height: 2868)

struct Spec: Decodable {
    let input: String
    let output: String
    let title: String
    let subtitle: String
    let dark: Bool?
}

let args = CommandLine.arguments
guard args.count == 3 else { fatalError("usage: compose.swift spec.json outdir") }
let specURL = URL(fileURLWithPath: args[1])
let baseDir = specURL.deletingLastPathComponent()
let outDir = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let specs = try JSONDecoder().decode([Spec].self, from: Data(contentsOf: specURL))

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Draws wrapped, centered text in a box (CoreGraphics origin is bottom-left), returns its height.
@discardableResult
func drawText(_ string: String, in ctx: CGContext, top: CGFloat, width: CGFloat, font: NSFont, color: CGColor, lineSpacing: CGFloat, measureOnly: Bool = false) -> CGFloat {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineSpacing = lineSpacing
    let attributed = NSAttributedString(string: string, attributes: [
        .font: font,
        .foregroundColor: NSColor(cgColor: color)!,
        .paragraphStyle: paragraph,
        .kern: -0.5,
    ])
    let setter = CTFramesetterCreateWithAttributedString(attributed)
    let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil)
    if measureOnly { return ceil(size.height) }
    let x = (canvas.width - width) / 2
    let rect = CGRect(x: x, y: canvas.height - top - ceil(size.height), width: width, height: ceil(size.height))
    let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
    CTFrameDraw(frame, ctx)
    return ceil(size.height)
}

for spec in specs {
    let dark = spec.dark ?? false
    guard let image = NSImage(contentsOf: baseDir.appendingPathComponent(spec.input)),
          let shot = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        fatalError("can't read \(spec.input)")
    }
    let ctx = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

    // Background: vertical gradient in the app's blue (or a deep navy for dark shots).
    let colors = dark ? [color(0x0B1220), color(0x1B2A4A)] : [color(0x1E6BFF), color(0x0A3FB8)]
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: canvas.height), end: CGPoint(x: canvas.width, y: 0), options: [])

    // Soft glow circles for depth.
    ctx.setFillColor(color(0xFFFFFF, 0.06))
    ctx.fillEllipse(in: CGRect(x: -300, y: canvas.height - 900, width: 1100, height: 1100))
    ctx.fillEllipse(in: CGRect(x: 700, y: -250, width: 1000, height: 1000))

    // Caption.
    let titleFont = NSFont.systemFont(ofSize: 104, weight: .heavy)
    let subtitleFont = NSFont.systemFont(ofSize: 54, weight: .medium)
    let textWidth: CGFloat = 1160
    var y: CGFloat = 200
    y += drawText(spec.title, in: ctx, top: y, width: textWidth, font: titleFont, color: color(0xFFFFFF), lineSpacing: 4)
    y += 34
    y += drawText(spec.subtitle, in: ctx, top: y, width: textWidth, font: subtitleFont, color: color(0xFFFFFF, 0.82), lineSpacing: 8)

    // Device: the screenshot with rounded corners inside a dark bezel, scaled to fit the rest.
    let deviceTop = max(y + 110, 640)
    let bezel: CGFloat = 26
    let maxDeviceWidth: CGFloat = 1040
    let scale = maxDeviceWidth / CGFloat(shot.width)
    let screenW = CGFloat(shot.width) * scale
    let screenH = CGFloat(shot.height) * scale
    let deviceW = screenW + bezel * 2
    let deviceX = (canvas.width - deviceW) / 2
    // Top-left based box, converted to CG bottom-left coordinates. It runs off the bottom edge.
    let deviceRect = CGRect(x: deviceX, y: canvas.height - deviceTop - (screenH + bezel * 2), width: deviceW, height: screenH + bezel * 2)
    let screenRect = deviceRect.insetBy(dx: bezel, dy: bezel)
    let outerRadius: CGFloat = 150
    let innerRadius = outerRadius - bezel

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -30), blur: 90, color: color(0x000000, 0.45))
    ctx.addPath(CGPath(roundedRect: deviceRect, cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil))
    ctx.setFillColor(color(0x111317))
    ctx.fillPath()
    ctx.restoreGState()

    // Thin metallic rim.
    ctx.addPath(CGPath(roundedRect: deviceRect.insetBy(dx: 3, dy: 3), cornerWidth: outerRadius - 3, cornerHeight: outerRadius - 3, transform: nil))
    ctx.setStrokeColor(color(0x5A6070))
    ctx.setLineWidth(6)
    ctx.strokePath()

    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: screenRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(shot, in: screenRect)
    ctx.restoreGState()

    let out = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: out)
    let png = rep.representation(using: .png, properties: [:])!
    try png.write(to: outDir.appendingPathComponent(spec.output))
    print("wrote \(spec.output)")
}
