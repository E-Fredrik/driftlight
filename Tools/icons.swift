// SPDX-License-Identifier: GPL-3.0-or-later
// The menu bar glyph and the mark inside windows: a plain grid instead of Vorssaint's logo, which its licence does not cover.
import AppKit
func draw(_ symbol: String, _ w: Int, _ h: Int, to path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: CGFloat(min(w, h)) * 0.8, weight: .semibold))!
    let k = min(CGFloat(w) / img.size.width, CGFloat(h) / img.size.height, 1), s = NSSize(width: img.size.width * k, height: img.size.height * k)
    img.draw(in: NSRect(x: (CGFloat(w) - s.width) / 2, y: (CGFloat(h) - s.height) / 2, width: s.width, height: s.height))
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
for path in CommandLine.arguments.dropFirst() { let r = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: path)))!; draw("square.grid.2x2.fill", r.pixelsWide, r.pixelsHigh, to: path) }
