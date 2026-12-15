// Draws the disk image's window background: normal and Retina sizes in one
// TIFF, which Finder picks between. Run it after changing the drawing:
//
//   swift scripts/dmg/background.swift scripts/dmg/background.tiff
//
// The icons and their names are Finder's own, placed by layout-dmg.sh. The
// frame and arrow here line up with the positions set there. Finder writes
// the names in black, so keep the area behind them light.
import AppKit

let size = NSSize(width: 660, height: 420)
let iconRowY: CGFloat = 205  // the y both icons are centred on

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// The waveform from the app icon, centred vertically on `midY`.
func drawWaveform(x: CGFloat, midY: CGFloat, scale: CGFloat, alpha: CGFloat) {
    let heights: [CGFloat] = [110, 210, 316, 238, 170, 118, 84]
    let gradient = NSGradient(starting: color(0xFFC83D, alpha), ending: color(0xFF8A1C, alpha))!
    for (index, height) in heights.enumerated() {
        let bar = NSRect(x: x + CGFloat(index) * 62 * scale, y: midY - height * scale / 2,
                         width: 38 * scale, height: height * scale)
        gradient.draw(in: NSBezierPath(roundedRect: bar, xRadius: bar.width / 2, yRadius: bar.width / 2), angle: 90)
    }
}

func drawCentred(_ text: String, midY: CGFloat, font: NSFont, color: NSColor) {
    let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    let bounds = string.size()
    string.draw(at: NSPoint(x: (size.width - bounds.width) / 2, y: midY - bounds.height / 2))
}

func drawBackground() {
    let window = NSRect(origin: .zero, size: size)
    NSGradient(starting: color(0xFBFCFE), ending: color(0xE6ECF5))!.draw(in: window, angle: 90)
    drawWaveform(x: -70, midY: iconRowY + 5, scale: 1.35, alpha: 0.13)

    let frame = NSBezierPath(roundedRect: NSRect(x: 60, y: 104, width: 540, height: 218), xRadius: 26, yRadius: 26)
    NSColor.white.setFill()
    frame.fill()
    color(0x16345F, 0.35).setStroke()
    frame.lineWidth = 1.5
    frame.stroke()

    drawWaveform(x: 267, midY: iconRowY, scale: 0.2, alpha: 1)
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 361, y: iconRowY))
    arrow.line(to: NSPoint(x: 392, y: iconRowY))
    arrow.move(to: NSPoint(x: 379, y: iconRowY - 13))
    arrow.line(to: NSPoint(x: 393, y: iconRowY))
    arrow.line(to: NSPoint(x: 379, y: iconRowY + 13))
    arrow.lineWidth = 7
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    color(0xFF9D27).setStroke()
    arrow.stroke()

    drawCentred("Wilco", midY: 56, font: .systemFont(ofSize: 28, weight: .bold), color: color(0x0F2A50))
    drawCentred("Drag Wilco onto Applications to install", midY: 356, font: .systemFont(ofSize: 14), color: color(0x3D5270))
}

func render(scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        .retagging(with: .sRGB)!
    rep.size = size
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    // Measure from the top, as Finder does.
    let flip = NSAffineTransform()
    let flipped = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = flipped
    flip.translateX(by: 0, yBy: size.height)
    flip.scaleX(by: 1, yBy: -1)
    flip.concat()
    drawBackground()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: background.swift <output.tiff>\n".utf8))
    exit(64)
}
let tiff = NSBitmapImageRep.representationOfImageReps(in: [render(scale: 1), render(scale: 2)], using: .tiff,
                                                      properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
try tiff.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
