// Draws the Driftlight app icon and writes Resources/AppIcon.icns (+ Resources/AppIcon.png preview).
// Run from the project root: swift scripts/make-icon.swift
import AppKit

let root = FileManager.default.currentDirectoryPath
let resources = root + "/Resources"
let iconset = NSTemporaryDirectory() + "AppIcon-\(getpid()).iconset"
try? FileManager.default.createDirectory(atPath: resources, withIntermediateDirectories: true)
try? FileManager.default.removeItem(atPath: iconset)
try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

/// Draws in a 1024 point space, scaled to `px` pixels.
func render(px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)

    // Apple's icon grid: 824 pt artwork inside a 1024 pt canvas
    let art = CGRect(x: 100, y: 100, width: 824, height: 824)
    let body = NSBezierPath(roundedRect: art, xRadius: 186, yRadius: 186)
    cg.saveGState()
    cg.addPath(body.cgPath); cg.clip()

    // dusk sky, the colours of the rainy window
    NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.25, blue: 0.46, alpha: 1),
                        NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.26, alpha: 1)])!
        .draw(in: art, angle: -90)
    // warm lamp glow low on the right
    NSGradient(colors: [NSColor(calibratedRed: 1.00, green: 0.72, blue: 0.40, alpha: 0.55),
                        NSColor(calibratedRed: 1.00, green: 0.72, blue: 0.40, alpha: 0)])!
        .draw(fromCenter: CGPoint(x: 720, y: 300), radius: 0, toCenter: CGPoint(x: 720, y: 300), radius: 560, options: [])

    // moon with a soft glow
    let moon = CGPoint(x: 690, y: 690), moonR: CGFloat = 104
    cg.saveGState()
    cg.setShadow(offset: .zero, blur: 70, color: NSColor(calibratedRed: 1, green: 0.8, blue: 0.5, alpha: 0.9).cgColor)
    NSGradient(colors: [NSColor(calibratedRed: 1.00, green: 0.90, blue: 0.66, alpha: 1),
                        NSColor(calibratedRed: 0.98, green: 0.66, blue: 0.38, alpha: 1)])!
        .draw(in: NSBezierPath(ovalIn: CGRect(x: moon.x - moonR, y: moon.y - moonR, width: moonR * 2, height: moonR * 2)), angle: -60)
    cg.restoreGState()

    // three drifting waves: sound and rain in one line
    let waves: [(y: CGFloat, alpha: CGFloat, amp: CGFloat)] = [(430, 0.55, 26), (545, 0.8, 36), (660, 1.0, 26)]
    for w in waves {
        let p = NSBezierPath()
        var x: CGFloat = 250
        p.move(to: CGPoint(x: x, y: w.y))
        while x <= 770 {
            x += 4
            let y = w.y + w.amp * sin((x - 250) / 170 * 2 * .pi)
            p.line(to: CGPoint(x: x, y: y))
        }
        p.lineWidth = 34; p.lineCapStyle = .round; p.lineJoinStyle = .round
        NSColor.white.withAlphaComponent(w.alpha).setStroke()
        p.stroke()
    }

    cg.restoreGState()
    // thin rim so the tile reads on light and dark backgrounds
    NSColor(calibratedWhite: 1, alpha: 0.12).setStroke()
    body.lineWidth = 6; body.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(name: String, px: Int)] = [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
    ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024),
]
for s in sizes {
    try! render(px: s.px).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(s.name).png"))
}
try! render(px: 1024).write(to: URL(fileURLWithPath: resources + "/AppIcon.png"))

let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset, "-o", resources + "/AppIcon.icns"]
try! task.run(); task.waitUntilExit()
try? FileManager.default.removeItem(atPath: iconset)
print(task.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")
