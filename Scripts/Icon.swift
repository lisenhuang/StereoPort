import AppKit

// Draw the same three panes used in the Mac sidebar and the headset header.
let directory = URL(filePath: CommandLine.arguments[1])
for dimension in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = dimension * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.current = graphics
        let context = graphics.cgContext
        context.scaleBy(x: Double(n) / 1024, y: Double(n) / 1024)
        let box = NSBezierPath(roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848),
                               xRadius: 195, yRadius: 195)
        NSGradient(colors: [
            NSColor(srgbRed: 0.10, green: 0.32, blue: 0.36, alpha: 1),
            NSColor(srgbRed: 0.03, green: 0.075, blue: 0.16, alpha: 1)
        ])!.draw(in: box, angle: -63)
        context.translateBy(x: 512, y: 512)
        context.rotate(by: .pi / 15)
        for index in (0...2).reversed() {
            let pane = NSBezierPath(roundedRect: CGRect(x: -269 + index * 104, y: -203,
                                                        width: 330, height: 406),
                                    xRadius: 100, yRadius: 100)
            pane.lineWidth = 43
            NSColor(srgbRed: 0.52, green: 1, blue: 0.86, alpha: 1 - Double(index) * 0.26).setStroke()
            pane.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(dimension)x\(dimension)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appending(path: name))
    }
}
