import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
  for scale in 1...2 {
    let pixels = size * scale
    let canvas = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
    let ctxt = NSGraphicsContext.current!.cgContext
    ctxt.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 95, y: 95, width: 834, height: 834), xRadius: 188, yRadius: 188)
    NSGradient(
      starting: NSColor(srgbRed: 0.07, green: 0.22, blue: 0.76, alpha: 1),
      ending: NSColor(srgbRed: 0.12, green: 0.72, blue: 0.98, alpha: 1))!.draw(in: tile, angle: 68)
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 220, y: 540))
    for (x, y) in [(792, 780), (550, 218), (467, 461), (675, 665), (422, 499), (220, 540)] {
      path.line(to: NSPoint(x: x, y: y))
    }
    path.close()
    NSColor.white.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 1 ? "" : "@2x"
    try canvas.representation(using: .png, properties: [:])!.write(
      to: destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
  }
}
