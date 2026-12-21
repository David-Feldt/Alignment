import AppKit
import CoreText

let size = 1024
let text = "al."

// Apple's New York serif, matching the app's headline face.
let desc = NSFont.systemFont(ofSize: 520, weight: .bold).fontDescriptor
    .withDesign(.serif)!
let font = NSFont(descriptor: desc, size: 520)!

// Opaque 1:1 bitmap — the App Store rejects icons with an alpha channel.
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
    bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: size * 4, bitsPerPixel: 32)!

let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext

ctx.setFillColor(NSColor.white.cgColor)
ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

let str = NSAttributedString(string: text, attributes: [
    .font: font,
    .foregroundColor: NSColor.black,
    .kern: 26.0,
])
let line = CTLineCreateWithAttributedString(str)
// Centre on the glyphs' optical box rather than the line box, so the
// mark sits dead centre regardless of ascender and descender slack.
let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
ctx.textPosition = CGPoint(x: (CGFloat(size) - ink.width) / 2 - ink.minX,
                           y: (CGFloat(size) - ink.height) / 2 - ink.minY)
CTLineDraw(line, ctx)

NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
