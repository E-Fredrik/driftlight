import AppKit
import Metal
import QuartzCore

/// `--photo-looks <wallpaper|card|takeover> <outdir> [look...]`: photographs looks offscreen, with their animations at an exact moment,
/// so no window covers the desktop. Three lines per look, on a stand-in wallpaper.
/// `HUSS_MS` takes several moments (milliseconds, with commas), `HUSS_LINES="a|b"` your own lines. `HUSS_HIT=RUDE!` photographs the four power hits of that line instead, each over the look's scenery at `HUSS_MS` (milliseconds).
func photoLooks(_ a: [String]) -> Bool {
    guard a.count >= 4, let mode = Backdrop(rawValue: a[2]), let gpu = MTLCreateSystemDefaultDevice() else {
        print("usage: --photo-looks <wallpaper|card|takeover> <outdir> [look...]"); return false
    }
    let out = URL(fileURLWithPath: a[3])
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let picked = a.dropFirst(4).compactMap { Look(rawValue: $0) }
    let size = CGSize(width: 1512, height: 982), w = Int(size.width), h = Int(size.height)
    let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
    td.usage = [.renderTarget, .shaderRead]; td.storageMode = .shared
    guard let texture = gpu.makeTexture(descriptor: td) else { return false }
    let env = ProcessInfo.processInfo.environment, shout = env["HUSS_HIT"], moments = env["HUSS_MS"]?.split(separator: ",").compactMap { Int($0) } ?? (shout == nil ? [1000] : [40, 90, 150, 260, 420, 1000])
    let lines = shout.map { [String](repeating: $0, count: LookScene.hits) } ?? env["HUSS_LINES"]?.components(separatedBy: "|") ?? ["How many times you really called", "I'm walking home on this evening with nobody around", "Hello again"]
    for look in picked.isEmpty ? Look.allCases.filter({ $0 != .classic && !$0.usesVideo }) : picked {
        let root = CAGradientLayer()
        root.colors = [NSColor(srgbRed: 0.25, green: 0.42, blue: 0.62, alpha: 1).cgColor, NSColor(srgbRed: 0.72, green: 0.48, blue: 0.52, alpha: 1).cgColor]
        root.frame = CGRect(origin: .zero, size: size)
        let scene = LookScene()
        scene.host.frame = root.bounds
        root.addSublayer(scene.host)
        let renderer = CARenderer(mtlTexture: texture, options: nil)
        renderer.layer = root; renderer.bounds = root.bounds
        for (n, line) in lines.enumerated() {
            if shout != nil {  // the look's own line first, so the scenery is there
                scene.show(look, LookContext(size: size, insets: NSEdgeInsets(), scale: 1, mode: mode, accent: .systemPink, palette: [.systemPink, .systemYellow, .systemTeal], reduce: false, history: [], cover: nil), "Before that", "", [], born: CACurrentMediaTime())
                CATransaction.flush(); RunLoop.current.run(until: Date().addingTimeInterval(0.7))
            }
            let born = CACurrentMediaTime()
            let c = LookContext(size: size, insets: NSEdgeInsets(top: 38, left: 0, bottom: 70, right: 0), scale: 1, mode: mode, accent: .systemPink,
                                palette: [.systemPink, .systemYellow, .systemTeal], reduce: false, history: Array(lines.prefix(n)), cover: nil,
                                calm: env["HUSS_LIVELY"] == nil, hit: shout == nil ? nil : n)
            scene.show(look, c, line, n + 1 >= lines.count || shout != nil ? "" : lines[n + 1], (0...lyricTokens(line).count).map { Double($0) * 0.3 },
                       roman: n == 2 && shout == nil ? "a reading of the line" : "", trans: n == 2 && shout == nil ? "and its translation" : "", born: born)
            func display(_ l: CALayer) { l.displayIfNeeded(); l.sublayers?.forEach(display); l.mask.map(display) }
            display(root)
            CATransaction.flush()
            if shout != nil { print("\(look) hit \(n) built and drawn in \(Int((CACurrentMediaTime() - born) * 1000)) ms") } else { RunLoop.current.run(until: Date().addingTimeInterval(0.75)) }  // the old line leaves
            for ms in moments {
            renderer.beginFrame(atTime: born + Double(ms) / 1000, timeStamp: nil)
            renderer.addUpdate(renderer.bounds); renderer.render(); renderer.endFrame()
            if let q = gpu.makeCommandQueue(), let b = q.makeCommandBuffer() { b.commit(); b.waitUntilCompleted() }
            usleep(60_000)
            var px = [UInt8](repeating: 0, count: w * h * 4)
            texture.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            guard let img = ctx?.makeImage(), let up = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            up.translateBy(x: 0, y: size.height); up.scaleBy(x: 1, y: -1)  // Metal's first row is the bottom one
            up.draw(img, in: root.bounds)
            guard let photo = up.makeImage() else { return false }
            try? NSBitmapImageRep(cgImage: photo).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(look.rawValue)-\(n)\(moments.count == 1 ? "" : String(format: "-%04d", ms)).png"))
            }
        }
        scene.hide()
    }
    return true
}
