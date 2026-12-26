import AppKit

for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = size * scale
    let b = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 90, y: 90, width: 844, height: 844), xRadius: 196, yRadius: 196)
    NSGradient(
      starting: NSColor(calibratedRed: 0.17, green: 0.23, blue: 0.32, alpha: 1),
      ending: NSColor(calibratedRed: 0.03, green: 0.06, blue: 0.12, alpha: 1))!.draw(
        in: tile, angle: -90)
    let ring = NSBezierPath()
    ring.appendArc(
      withCenter: NSPoint(x: 504, y: 514), radius: 264, startAngle: 48, endAngle: 360,
      clockwise: false)
    ring.line(to: NSPoint(x: 550, y: 514))
    ring.lineWidth = 92
    ring.lineJoinStyle = .round
    ring.lineCapStyle = .round
    NSColor.white.setStroke()
    ring.stroke()
    let mark = NSBezierPath()
    mark.move(to: NSPoint(x: 634, y: 361))
    mark.line(to: NSPoint(x: 711, y: 283))
    mark.line(to: NSPoint(x: 861, y: 463))
    mark.lineCapStyle = .round
    mark.lineJoinStyle = .round
    mark.lineWidth = 150
    NSColor(calibratedRed: 0.055, green: 0.088, blue: 0.15, alpha: 1).setStroke()
    mark.stroke()
    mark.lineWidth = 83
    NSColor(calibratedRed: 0.18, green: 0.91, blue: 0.98, alpha: 1).setStroke()
    mark.stroke()
    let suffix = scale == 2 ? "@2x" : ""
    try b.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: "Icon.iconset/icon_\(size)x\(size)\(suffix).png"))
  }
}
