import AppKit
import AVFoundation
import WebKit
import IOKit.ps
import ServiceManagement
import ImageIO

// MARK: - Library (Wallpaper Engine compatible project.json folders)

struct Item {
    let dir: URL, title: String, type: String, file: String
    var fileURL: URL { dir.appendingPathComponent(file) }
}

enum Library {
    static let supported = ["video", "web"]  // ponytail: WE "scene" (.pkg/.tex) needs its own renderer
    static let support: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Driftlight")
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("Library"), withIntermediateDirectories: true)
        return u
    }()
    static var root: URL { support.appendingPathComponent("Library") }

    static func parse(_ dir: URL) -> Item? {
        guard var d = try? Data(contentsOf: dir.appendingPathComponent("project.json")) else { return nil }
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d.removeFirst(3) }  // WE files sometimes carry a BOM
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let type = (j["type"] as? String)?.lowercased(), let file = j["file"] as? String else { return nil }
        // trust boundary: community project.json must not point outside its own folder
        let base = dir.standardizedFileURL.path + "/"
        guard dir.appendingPathComponent(file).standardizedFileURL.path.hasPrefix(base) else { return nil }
        return Item(dir: dir, title: j["title"] as? String ?? dir.lastPathComponent, type: type, file: file)
    }

    static func items() -> [Item] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .compactMap(parse).filter { supported.contains($0.type) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// `src` is a workshop `content/431960` folder (many items) or a single item folder.
    static func importWE(from src: URL) -> (copied: Int, skipped: Int) {
        let fm = FileManager.default
        let dirs = fm.fileExists(atPath: src.appendingPathComponent("project.json").path)
            ? [src]
            : ((try? fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil)) ?? []).filter(\.hasDirectoryPath)
        var copied = 0, skipped = 0
        for d in dirs {
            guard let it = parse(d), supported.contains(it.type) else { skipped += 1; continue }
            let dst = root.appendingPathComponent(d.lastPathComponent)
            if fm.fileExists(atPath: dst.path) { continue }
            do { try fm.copyItem(at: d, to: dst); copied += 1 } catch { skipped += 1 }
        }
        return (copied, skipped)
    }
}

// MARK: - Wallpaper window (one per screen, sits under desktop icons)

final class PlayerView: NSView {
    override func makeBackingLayer() -> CALayer { AVPlayerLayer() }
    var pl: AVPlayerLayer { layer as! AVPlayerLayer }
}

final class WallpaperWindow: NSWindow {
    let pv = PlayerView()
    let stage = LyricStage()
    var looper: AVPlayerLooper?
    var guardObs: NSKeyValueObservation?
    var web: WKWebView?
    var item: Item?
    var playing = false

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isOpaque = true; hasShadow = false; ignoresMouseEvents = true; isReleasedWhenClosed = false
        backgroundColor = .black
        setFrame(screen.frame, display: false)
        let root = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        contentView = root
        pv.wantsLayer = true
        pv.frame = root.bounds; pv.autoresizingMask = [.width, .height]
        root.addSubview(pv)
        stage.frame = root.bounds; stage.autoresizingMask = [.width, .height]
        root.addSubview(stage)
        orderFront(nil)
    }

    func show(_ it: Item) {
        item = it; looper = nil; guardObs = nil; playing = false
        pv.pl.player = nil; web?.removeFromSuperview(); web = nil
        if it.type == "video" {
            let p = AVQueuePlayer()
            p.isMuted = true
            looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: it.fileURL))
            pv.pl.player = p
            pv.pl.videoGravity = .resizeAspectFill
            // If the system pauses us behind our back (Space switch, display change), resume. Event driven, no polling.
            guardObs = p.observe(\.timeControlStatus) { [weak self] p, _ in
                DispatchQueue.main.async { if self?.playing == true, p.timeControlStatus == .paused { p.play() } }
            }
        } else {
            let w = WKWebView(frame: pv.frame, configuration: WKWebViewConfiguration())
            w.autoresizingMask = [.width, .height]
            contentView!.addSubview(w, positioned: .above, relativeTo: pv)
            web = w
        }
    }

    func setPlaying(_ on: Bool) {
        guard on != playing else { return }
        playing = on
        if let p = pv.pl.player { on ? p.play() : p.pause() }
        if let w = web, let it = item {  // blank page = zero JS/GPU work while paused
            if on { w.loadFileURL(it.fileURL, allowingReadAccessTo: it.dir) } else { w.load(URLRequest(url: URL(string: "about:blank")!)) }
        }
    }

    func setLyric(_ cur: String, _ next: String, _ delays: [Double] = [], _ roman: String = "") { stage.show(cur, next, delays, roman) }
}

// MARK: - Animated lyrics
// Kinetic typography: every line lands in a different zone of the screen with a random entrance (pop, rise, slide, drop,
// zoom), words staggered one by one, the longest word in an accent colour. Core Animation only runs when a line changes,
// so between lines the stage costs nothing.

final class LyricStage: NSView {
    private struct Zone { let x: CGFloat, y: CGFloat, align: NSTextAlignment }
    private enum Shape: CaseIterable { case straight, arcUp, arcDown, wave, tiltUp, tiltDown }
    private static let zones: [Zone] = [
        Zone(x: 0.27, y: 0.76, align: .left), Zone(x: 0.73, y: 0.76, align: .right), Zone(x: 0.50, y: 0.52, align: .center),
        Zone(x: 0.27, y: 0.30, align: .left), Zone(x: 0.73, y: 0.30, align: .right), Zone(x: 0.50, y: 0.14, align: .center),
        Zone(x: 0.50, y: 0.84, align: .center), Zone(x: 0.22, y: 0.52, align: .left), Zone(x: 0.78, y: 0.52, align: .right),
    ]
    private static let accents: [NSColor] = [.systemPink, .systemYellow, .systemTeal, .systemMint, .systemOrange, .systemPurple, .systemCyan]
    private static let styleCount = 7
    /// Colours taken from the album art of the playing song (empty = random accents).
    static var palette: [NSColor] = []
    private var current: CALayer?
    private var lastZone = -1
    private var lastStyle = -1

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }

    private func attr(_ s: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight) -> NSAttributedString {
        var f = NSFont.systemFont(ofSize: size, weight: weight)
        if let d = f.fontDescriptor.withDesign(.rounded), let r = NSFont(descriptor: d, size: size) { f = r }
        return NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color])
    }

    func show(_ cur: String, _ next: String, _ delays: [Double] = [], _ roman: String = "") {
        guard let host = layer else { return }
        if let old = current {  // previous line leaves with a quick fade and shrink
            current = nil
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
            old.opacity = 0
            old.transform = CATransform3DMakeScale(0.94, 0.94, 1)
            CATransaction.commit()
        }
        let toks = lyricTokens(cur)
        let words = toks.map { $0.text }
        guard !words.isEmpty, bounds.width > 100 else { return }

        let k = max(0.8, min(2.0, bounds.width / 1512))
        let n = cur.utf16.reduce(0) { $0 + (isCJKUnit($1) ? 2 : 1) }  // Han and kana glyphs are about twice as wide
        let size: CGFloat = (n <= 18 ? 84 : n <= 32 ? 68 : n <= 48 ? 56 : 46) * k
        var zi = Int.random(in: 0..<Self.zones.count)
        if zi == lastZone { zi = (zi + 1) % Self.zones.count }
        lastZone = zi
        let z = Self.zones[zi]
        let maxW = bounds.width * (z.align == .center ? 0.6 : 0.42)
        let accent = Self.palette.randomElement() ?? Self.accents.randomElement()!
        let longest = words.indices.max { words[$0].count < words[$1].count }
        let scale = window?.backingScaleFactor ?? 2
        let lineH = ceil(size * 1.18), gap = size * 0.28
        func gapBefore(_ i: Int) -> CGFloat { toks[i].space ? gap : size * 0.04 }  // no spaces between Han/kana characters
        let cjkLine = toks.filter { $0.text.utf16.count == 1 && isCJKUnit($0.text.utf16.first!) }.count * 2 > toks.count

        // 1. measure and flow words into rows
        var attrs: [NSAttributedString] = [], ws: [CGFloat] = []
        for (i, w) in words.enumerated() {
            let a = attr(w, size, (cjkLine || i == longest) ? accent : .white, .heavy)
            attrs.append(a); ws.append(ceil(a.size().width) + 2)
        }
        var rows: [[Int]] = [[]], rw: [CGFloat] = [0]
        for i in words.indices {
            if !rows[rows.count - 1].isEmpty && rw[rw.count - 1] + gapBefore(i) + ws[i] > maxW { rows.append([]); rw.append(0) }
            rw[rw.count - 1] += (rows[rows.count - 1].isEmpty ? 0 : gapBefore(i)) + ws[i]
            rows[rows.count - 1].append(i)
        }
        let W = max(rw.max() ?? 0, next.isEmpty && roman.isEmpty ? 0 : maxW * 0.8)  // group is as wide as its widest part, so edge clamping is right

        // 2. pick a curve; each word rides it and is rotated to the tangent
        var shape = Shape.allCases.randomElement()!
        if W < size * 4 { shape = .straight }
        let amp = size * CGFloat.random(in: 0.35...0.7)
        let slope: CGFloat = shape == .tiltUp ? 0.16 : -0.16
        let pad: CGFloat
        switch shape {
        case .straight: pad = 0
        case .arcUp, .arcDown: pad = amp * 1.1
        case .wave: pad = amp * 0.7
        case .tiltUp, .tiltDown: pad = abs(slope) * W / 2 + lineH * 0.3
        }
        func warp(_ cx: CGFloat) -> (dy: CGFloat, angle: CGFloat) {
            let u = cx / max(W, 1)
            switch shape {
            case .straight: return (0, 0)
            case .arcUp: return (amp * (1 - pow(2 * u - 1, 2)), atan(-4 * amp * (2 * u - 1) / W))
            case .arcDown: return (-amp * (1 - pow(2 * u - 1, 2)), atan(4 * amp * (2 * u - 1) / W))
            case .wave:
                let ph = 2 * CGFloat.pi * 1.25 * u
                return (amp * 0.6 * sin(ph), atan(amp * 0.6 * 2 * CGFloat.pi * 1.25 / W * cos(ph)))
            case .tiltUp, .tiltDown: return (slope * (cx - W / 2), atan(slope))
            }
        }

        let nextH: CGFloat = next.isEmpty ? 0 : ceil(size * 0.42 * 1.3) * 2 + size * 0.15
        let romH: CGFloat = roman.isEmpty ? 0 : ceil(size * 0.4 * 1.3) * 2 + size * 0.1
        let H = lineH * CGFloat(rows.count) + nextH + romH + 2 * pad

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let g = CALayer()
        g.bounds = CGRect(x: 0, y: 0, width: W, height: H)
        let m = 40 * k
        g.position = CGPoint(x: min(max(z.x * bounds.width, W / 2 + m), max(W / 2 + m, bounds.width - W / 2 - m)),
                             y: min(max(z.y * bounds.height, H / 2 + m), max(H / 2 + m, bounds.height - H / 2 - m)))
        g.shadowColor = NSColor.black.cgColor; g.shadowOpacity = 0.55; g.shadowRadius = 10 * k; g.shadowOffset = .zero
        var wordLayers: [CALayer] = []
        var lits: [CATextLayer] = []
        let timed = delays.count == words.count + 1
        let soft = size * 0.35  // width of the soft leading edge of the fill
        for (r, row) in rows.enumerated() {
            var x: CGFloat = z.align == .left ? 0 : z.align == .right ? W - rw[r] : (W - rw[r]) / 2
            let cyBase = H - pad - lineH * (CGFloat(r) + 0.5)
            for i in row {
                let c = CALayer()
                c.bounds = CGRect(x: 0, y: 0, width: ws[i], height: lineH)
                let cx = x + ws[i] / 2, w = warp(cx)
                c.position = CGPoint(x: cx, y: cyBase + w.dy)
                if w.angle != 0 { c.transform = CATransform3DMakeRotation(w.angle, 0, 0, 1) }
                let dim = CATextLayer(), lit = CATextLayer()
                for t in [dim, lit] { t.string = attrs[i]; t.contentsScale = scale; t.frame = c.bounds; c.addSublayer(t) }
                dim.opacity = 0.38  // not yet sung
                if timed {  // bright copy is revealed left to right by a soft-edged mask
                    let m = CAGradientLayer()
                    m.frame = CGRect(x: 0, y: 0, width: ws[i] + soft, height: lineH)
                    m.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
                    m.locations = [0, NSNumber(value: Double(ws[i] / (ws[i] + soft))), 1]
                    m.startPoint = CGPoint(x: 0, y: 0.5); m.endPoint = CGPoint(x: 1, y: 0.5)
                    lit.mask = m
                }
                g.addSublayer(c); wordLayers.append(c); lits.append(lit)
                x += ws[i] + (i + 1 < words.count ? gapBefore(i + 1) : 0)
            }
        }
        var romanLayer: CATextLayer?
        if !roman.isEmpty {  // pinyin / romaji / romanization of the line, between it and the next line
            let t = CATextLayer()
            t.string = attr(roman, size * 0.4, accent.blended(withFraction: 0.55, of: .white) ?? .white, .semibold)
            t.contentsScale = scale; t.isWrapped = true; t.truncationMode = .end; t.anchorPoint = .zero
            t.alignmentMode = z.align == .left ? .left : z.align == .right ? .right : .center
            t.bounds = CGRect(x: 0, y: 0, width: W, height: romH - size * 0.1)
            t.position = CGPoint(x: 0, y: nextH)
            g.addSublayer(t); romanLayer = t
        }
        var nextLayer: CATextLayer?
        if !next.isEmpty {
            let t = CATextLayer()
            t.string = attr(next, size * 0.42, NSColor.white.withAlphaComponent(0.6), .semibold)
            t.contentsScale = scale; t.isWrapped = true; t.truncationMode = .end; t.anchorPoint = .zero
            t.alignmentMode = z.align == .left ? .left : z.align == .right ? .right : .center
            t.bounds = CGRect(x: 0, y: 0, width: W, height: nextH - size * 0.15)
            t.position = .zero
            g.addSublayer(t); nextLayer = t
        }
        host.addSublayer(g)
        current = g
        CATransaction.commit()

        // 3. entrance. All motion is additive so it stacks on each word's curve rotation and position.
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var style = Int.random(in: 0..<Self.styleCount)
        if style == lastStyle { style = (style + 1) % Self.styleCount }
        lastStyle = style
        let now = g.convertTime(CACurrentMediaTime(), from: nil)
        let from = CGPoint(x: (Bool.random() ? 1 : -1) * CGFloat.random(in: 280...480) * k,
                           y: (Bool.random() ? 1 : -1) * CGFloat.random(in: 120...300) * k)
        let th0 = CGFloat.random(in: 0..<2 * CGFloat.pi)
        for (i, l) in wordLayers.enumerated() {
            let enterS = Double(i) * 0.055, enterE = enterS + 0.25
            let t0 = now + enterS
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.25; fade.beginTime = t0; fade.fillMode = .backwards
            l.add(fade, forKey: "fade")
            if timed {
                // progressive fill: the bright mask sweeps across the word from its start to its end time
                let s0 = delays[i], e0 = min(max(delays[i + 1], s0 + 0.12), s0 + 3)
                if e0 > 0, let m = lits[i].mask {
                    let a = CABasicAnimation(keyPath: "position.x")
                    a.isAdditive = true; a.fromValue = -m.bounds.width; a.toValue = 0
                    a.duration = e0 - s0; a.beginTime = now + s0; a.fillMode = .backwards
                    a.timingFunction = CAMediaTimingFunction(name: .linear)
                    m.add(a, forKey: "wipe")
                }
                if !reduce && s0 > enterE {  // small pop as the word starts being sung
                    func pulse(_ key: String, _ from: CGFloat) {
                        let p = CASpringAnimation(keyPath: key)
                        p.fromValue = from; p.toValue = 0; p.isAdditive = true
                        p.mass = 1; p.stiffness = 230; p.damping = 11; p.initialVelocity = 0
                        p.duration = p.settlingDuration; p.beginTime = now + s0
                        l.add(p, forKey: key + ".sung")
                    }
                    pulse("transform.scale", 0.2)
                    pulse("position.y", -10 * k)
                }
            }
            if reduce { continue }
            let dir: CGFloat = Bool.random() ? 1 : -1
            func spring(_ key: String, _ from: CGFloat) -> CASpringAnimation {
                let a = CASpringAnimation(keyPath: key)
                a.fromValue = from; a.toValue = 0; a.isAdditive = true
                a.mass = 1; a.stiffness = 170; a.damping = 12; a.initialVelocity = 0
                a.duration = a.settlingDuration; a.beginTime = t0; a.fillMode = .backwards
                return a
            }
            func path(_ a: CAKeyframeAnimation, _ duration: CFTimeInterval) -> CAKeyframeAnimation {
                a.isAdditive = true; a.duration = duration; a.beginTime = t0; a.fillMode = .backwards
                a.timingFunction = CAMediaTimingFunction(controlPoints: 0.15, 0.85, 0.25, 1)
                return a
            }
            switch style {
            case 0: l.add(spring("transform.scale", -0.7), forKey: "pop")
            case 1: l.add(spring("position.y", -70 * k), forKey: "rise")
            case 2: l.add(spring("position.x", 160 * k * dir), forKey: "slide")
            case 3:
                l.add(spring("position.y", 110 * k), forKey: "drop")
                l.add(spring("transform.rotation.z", 0.28 * dir), forKey: "tilt")
            case 4:
                let z = CABasicAnimation(keyPath: "transform.scale")
                z.fromValue = 0.9; z.toValue = 0; z.isAdditive = true; z.duration = 0.5; z.beginTime = t0; z.fillMode = .backwards
                z.timingFunction = CAMediaTimingFunction(name: .easeOut)
                l.add(z, forKey: "zoom")
            case 5:  // swoop: fly in along a curved path from off to one side
                let a = CAKeyframeAnimation(keyPath: "position")
                let p = CGMutablePath()
                p.move(to: from)
                p.addQuadCurve(to: .zero, control: CGPoint(x: from.x * 0.5 - from.y * 0.7, y: from.y * 0.5 + from.x * 0.7))
                a.path = p
                l.add(path(a, 0.8), forKey: "swoop")
                l.add(spring("transform.rotation.z", 0.5 * dir), forKey: "tilt")
            default:  // orbit: spiral in to the final spot
                let a = CAKeyframeAnimation(keyPath: "position")
                let R = 170 * k
                a.values = (0...32).map { j -> NSValue in
                    let f = CGFloat(j) / 32, r = R * pow(1 - f, 1.6), ang = th0 + f * 2.2 * CGFloat.pi
                    return NSValue(point: CGPoint(x: r * cos(ang), y: r * sin(ang)))
                }
                l.add(path(a, 0.9), forKey: "orbit")
            }
        }
        if let t = romanLayer {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 0; f.toValue = 1; f.duration = 0.35; f.beginTime = now + 0.3; f.fillMode = .backwards
            t.add(f, forKey: "fade")
        }
        if let t = nextLayer {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 0; f.toValue = 1; f.duration = 0.4; f.beginTime = now + 0.45; f.fillMode = .backwards
            t.add(f, forKey: "fade")
        }
        if !reduce {  // slow drift for the life of the line
            let d = CABasicAnimation(keyPath: "position.y")
            d.isAdditive = true; d.fromValue = 0; d.toValue = 14 * k; d.duration = 8; d.fillMode = .forwards; d.isRemovedOnCompletion = false
            g.add(d, forKey: "drift")
        }
    }
}

/// Han and kana have no spaces between words.
func isCJKUnit(_ c: unichar) -> Bool { (0x3040...0x30FF).contains(c) || (0x3400...0x9FFF).contains(c) || (0xF900...0xFAFF).contains(c) }

/// Words of a lyric line: runs split at spaces, with every Han or kana character on its own.
/// `space` = a space came before it; `at` = its UTF-16 offset in the line.
func lyricTokens(_ s: String) -> [(text: String, space: Bool, at: Int)] {
    let ns = s as NSString
    var out: [(text: String, space: Bool, at: Int)] = []
    var start = -1, space = false, sawSpace = true
    func close(_ end: Int) {
        if start >= 0 { out.append((ns.substring(with: NSRange(location: start, length: end - start)), space, start)); start = -1 }
    }
    for i in 0..<ns.length {
        let c = ns.character(at: i)
        if c == 32 { close(i); sawSpace = true; continue }
        if isCJKUnit(c) { close(i); out.append((ns.substring(with: NSRange(location: i, length: 1)), sawSpace, i)); sawSpace = false; continue }
        if start < 0 { start = i; space = sawSpace; sawSpace = false }
    }
    close(ns.length)
    return out
}

func lyricText(_ cur: String, _ next: String) -> NSAttributedString {
    let sh = NSShadow(); sh.shadowBlurRadius = 8; sh.shadowColor = .black; sh.shadowOffset = .zero
    let ps = NSMutableParagraphStyle(); ps.alignment = .center; ps.paragraphSpacing = 6
    let s = NSMutableAttributedString(string: cur + "\n", attributes: [
        .font: NSFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: NSColor.white, .shadow: sh, .paragraphStyle: ps])
    s.append(NSAttributedString(string: next, attributes: [
        .font: NSFont.systemFont(ofSize: 20, weight: .medium), .foregroundColor: NSColor.white.withAlphaComponent(0.55),
        .shadow: sh, .paragraphStyle: ps]))
    return s
}

// MARK: - Lock screen lyrics
// Same trick Atoll uses (via the MIT SkyLightWindow package): private SkyLight calls create a space that sits above the
// lock screen, and a window moved into it stays visible while locked. Private API: Apple can break it in any macOS update.

enum SkyLight {
    private typealias Conn = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Level = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    private static var space: (cid: Int32, sid: Int32, add: Add)?

    /// Returns false if the private symbols are missing (macOS changed), so callers can degrade quietly.
    static func delegate(_ w: NSWindow) -> Bool {
        if space == nil {
            guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
                  let a = dlsym(h, "SLSMainConnectionID"), let b = dlsym(h, "SLSSpaceCreate"),
                  let c = dlsym(h, "SLSSpaceSetAbsoluteLevel"), let d = dlsym(h, "SLSShowSpaces"),
                  let e = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return false }
            let cid = unsafeBitCast(a, to: Conn.self)()
            let sid = unsafeBitCast(b, to: Create.self)(cid, 1, 0)
            _ = unsafeBitCast(c, to: Level.self)(cid, sid, 400)  // 400 = notification-center-at-lock-screen level
            _ = unsafeBitCast(d, to: Show.self)(cid, [sid] as CFArray)
            space = (cid, sid, unsafeBitCast(e, to: Add.self))
        }
        guard let s = space else { return false }
        return s.add(s.cid, s.sid, [w.windowNumber] as CFArray, 7) == 0
    }
}

final class LockOverlay {
    private var window: NSWindow?
    private let label = NSTextField(wrappingLabelWithString: "")
    private var cur = "", next = ""
    private(set) var failed = false

    func setLyric(_ c: String, _ n: String) {
        cur = c; next = n
        label.attributedStringValue = lyricText(c, n)
        label.isHidden = c.isEmpty && n.isEmpty
    }

    func show() {
        guard !failed, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let f = screen.frame
        let rect = NSRect(x: f.minX, y: f.minY + f.height * 0.06, width: f.width, height: 130)
        if window == nil {
            let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
            label.alignment = .center; label.frame = NSRect(origin: .zero, size: rect.size); label.autoresizingMask = [.width, .height]
            w.contentView = NSView(frame: NSRect(origin: .zero, size: rect.size))
            w.contentView!.addSubview(label)
            w.orderFront(nil)
            if !SkyLight.delegate(w) { failed = true; w.orderOut(nil); return }
            window = w
        }
        window?.setFrame(rect, display: true)
        setLyric(cur, next)
        window?.orderFront(nil)
    }

    /// Never closed: Atoll notes that destroying a delegated window can crash SkyLight, so just hide it.
    func hide() { window?.orderOut(nil) }
}

// MARK: - Lyrics (event driven: Spotify/Music notifications, LRCLIB synced lyrics, one-shot timers, no polling)

final class Lyrics {
    typealias Line = (t: Double, s: String)
    /// (current line, next line, seconds from now until each word of the current line is sung)
    var onLine: (String, String, [Double], String) -> Void = { _, _, _, _ in }  // the 4th is the romanization of the current line ("" = none)
    var onPalette: ([NSColor]) -> Void = { _ in }
    var romanize = true
    private var ja = false  // song has kana: read Han characters as Japanese, not Mandarin
    struct Track { var lines: [Line]; var words: [[Double]] }  // words[i] = song time (s) each word of line i starts, plus one last entry: when the line's last word ends; [] = no timing
    private var lines: [Line] = []
    private var words: [[Double]] = []
    private var cache: [String: Track] = [:]
    private var base = Date(), key = ""
    private var app = "Spotify"
    private var emitted = -2  // index of the line last shown, so ticks do not replay its animation
    private var timer: Timer?
    private static let names = ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"]

    func start() {
        for n in Lyrics.names {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(changed(_:)), name: Notification.Name(n), object: nil)
        }
    }
    func stop() { DistributedNotificationCenter.default().removeObserver(self); reset() }

    private func reset() { timer?.invalidate(); timer = nil; lines = []; words = []; key = ""; emitted = -2; ja = false; onLine("", "", [], ""); onPalette([]) }

    @objc private func changed(_ n: Notification) {
        let u = n.userInfo ?? [:]
        let ms = ((u["Duration"] ?? u["Total Time"]) as? NSNumber)?.doubleValue ?? 0
        let pos = (u["Playback Position"] as? NSNumber)?.doubleValue ?? Lyrics.musicPosition()
        handle(state: u["Player State"] as? String ?? "", name: u["Name"] as? String, artist: u["Artist"] as? String, ms: ms, pos: pos,
               app: n.name.rawValue.lowercased().contains("spotify") ? "Spotify" : "Music")
    }

    /// Notifications only fire on changes, so read the current track once at launch (or when lyrics are switched on).
    func syncNow() {
        for (bid, app, scale) in [("com.spotify.client", "Spotify", 1.0), ("com.apple.Music", "Music", 1000.0)] {
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty else { continue }  // never launch the player
            let src = "tell application \"\(app)\" to return (player state as text) & \"|||\" & (name of current track) & \"|||\" & (artist of current track) & \"|||\" & (duration of current track as text) & \"|||\" & (player position as text)"
            guard let out = NSAppleScript(source: src)?.executeAndReturnError(nil).stringValue else { continue }
            let p = out.components(separatedBy: "|||")
            guard p.count == 5, p[0] == "playing" else { continue }
            let num = { (t: String) in Double(t.replacingOccurrences(of: ",", with: ".")) ?? 0 }
            handle(state: "Playing", name: p[1], artist: p[2], ms: num(p[3]) * scale, pos: num(p[4]), app: app)
            return
        }
    }

    private func handle(state: String, name: String?, artist: String?, ms: Double, pos: Double, app: String) {
        guard state == "Playing", let name, let artist else { reset(); return }
        self.app = app
        let k = "\(artist)|\(name)"
        // same track = resume or seek: ask the player where it really is instead of trusting the event
        base = Date().addingTimeInterval(-(k == key ? (Lyrics.position(of: app) ?? pos) : pos))
        if k == key { schedule(force: true); return }
        key = k; emitted = -2; timer?.invalidate(); lines = []; words = []; onLine("", "", [], ""); onPalette([])
        Lyrics.fetchPalette(app: app) { [weak self] p in if self?.key == k { self?.onPalette(p) } }
        if let c = cache[k] { load(c); schedule(force: true); return }
        Lyrics.fetch(name: name, artist: artist, secs: ms / 1000) { [weak self] tr in
            guard let self else { return }
            if self.cache.count > 50 { self.cache.removeAll() }
            self.cache[k] = tr
            guard self.key == k else { return }
            self.load(tr); self.resync(); self.schedule(force: true)
        }
    }

    private func load(_ t: Track) {
        lines = t.lines; words = t.words
        ja = t.lines.contains { $0.s.utf16.contains { (0x3040...0x30FF).contains($0) } }
    }

    /// lrclib `get` 404s when its stored length differs from the player's by more than ~2s, so fall back to `search`
    /// and take the entry with the closest length (also retry without "- Remastered" / "(feat. x)" suffixes).
    /// Entries with a `lyricsfile` carry per-word timing; otherwise word times are estimated later.
    static func fetch(name: String, artist: String, secs: Double, done: @escaping (Track) -> Void) {
        func call(_ path: String, _ items: [URLQueryItem], _ cb: @escaping (Any?) -> Void) {
            var c = URLComponents(string: "https://lrclib.net/api/\(path)")!
            c.queryItems = items
            var r = URLRequest(url: c.url!, timeoutInterval: 10)
            r.setValue("Driftlight/0.1", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: r) { d, _, _ in cb(d.flatMap { try? JSONSerialization.jsonObject(with: $0) }) }.resume()
        }
        func track(_ o: Any?) -> Track? {
            guard let d = o as? [String: Any] else { return nil }
            if let f = d["lyricsfile"] as? String, let t = parseFile(f) { return t }
            if let s = d["syncedLyrics"] as? String { let l = parse(s); if !l.isEmpty { return Track(lines: l, words: []) } }
            return nil
        }
        let finish: (Track) -> Void = { t in DispatchQueue.main.async { done(t) } }
        let clean = name.replacingOccurrences(of: #"\s*[-(\[].*$"#, with: "", options: .regularExpression)
        func search(_ title: String, _ next: (() -> Void)?) {
            call("search", [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)]) { o in
                let best = (o as? [[String: Any]])?
                    .filter { track($0) != nil }
                    .min { abs((($0["duration"] as? Double) ?? 0) - secs) < abs((($1["duration"] as? Double) ?? 0) - secs) }
                if let t = track(best) { finish(t) } else if let next { next() } else { finish(Track(lines: [], words: [])) }
            }
        }
        var q: [URLQueryItem] = [.init(name: "track_name", value: name), .init(name: "artist_name", value: artist)]
        if secs > 0 { q.append(.init(name: "duration", value: String(Int(secs)))) }
        call("get", q) { o in
            if let t = track(o) { finish(t) }
            else { search(name, clean != name && !clean.isEmpty ? { search(clean, nil) } : nil) }
        }
    }

    /// Spotify may not announce a seek (or may report a stale position), so compare our clock with the player's real
    /// position on every tick and jump to it if they differ. Returns true when the clock moved.
    @discardableResult private func resync() -> Bool {
        guard let pos = Lyrics.position(of: app) else { return false }
        let e = Date().timeIntervalSince(base)
        guard abs(e - pos) > 0.7 else { return false }
        base = Date().addingTimeInterval(-pos)
        if CommandLine.arguments.contains("--debug-lyrics") {
            FileHandle.standardError.write(String(format: "resync: clock was off by %.1fs\n", e - pos).data(using: .utf8)!)
        }
        return true
    }

    private func schedule(force: Bool = false) {
        timer?.invalidate()
        guard !lines.isEmpty else { return }
        let e = Date().timeIntervalSince(base)
        let i = lines.lastIndex { $0.t <= e }
        let next = (i ?? -1) + 1
        if force || (i ?? -1) != emitted {
            emitted = i ?? -1
            var delays: [Double] = []
            var roman = ""
            if let i {
                if romanize { roman = Lyrics.romanize(lines[i].s, ja: ja) }
                let ws = lyricTokens(lines[i].s).map { $0.text }
                if i < words.count, words[i].count == ws.count + 1 {
                    delays = words[i].map { $0 - e }  // real per-word timing (+ end of line)
                } else {  // estimate: spread words over ~80% of the gap to the next line, by character count
                    let gapEnd = next < lines.count ? lines[next].t : lines[i].t + 6
                    let dur = min(max((gapEnd - lines[i].t) * 0.8, 0.6), 7)
                    let total = Double(max(1, ws.reduce(0) { $0 + $1.count }))
                    var acc = 0.0
                    for w in ws { delays.append(lines[i].t + dur * acc / total - e); acc += Double(w.count) }
                    delays.append(lines[i].t + dur - e)
                }
                if CommandLine.arguments.contains("--debug-lyrics") {
                    FileHandle.standardError.write(String(format: "line %d at %.1fs: %d words, real timing: %@, romanization chars: %d\n", i, e, ws.count,
                        (i < words.count && words[i].count == ws.count + 1) ? "true" : "false", roman.count).data(using: .utf8)!)
                }
            }
            onLine(i.map { lines[$0].s } ?? "", next < lines.count ? lines[next].s : "", delays, roman)
        }
        guard next < lines.count else { return }
        // wake at the next line, but at least every 2.5s so a seek is noticed quickly
        let t = Timer(timeInterval: min(max(0.05, lines[next].t - e), 2.5), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.schedule(force: self.resync())
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Latin reading of a line in a script without an alphabet: pinyin (tone marks) for Han, romaji for kana and for Han in
    /// a song that has kana, Revised Romanization for Hangul, and macOS's own transliteration for Thai, Cyrillic, Arabic and the
    /// rest. "" when the line is already Latin.
    static func romanize(_ s: String, ja: Bool) -> String {
        let kana = s.utf16.contains { (0x3040...0x30FF).contains($0) }
        let han = s.utf16.contains { (0x3400...0x9FFF).contains($0) }
        var out: String
        if han || kana {
            let cf = s as CFString
            let loc = Locale(identifier: kana || ja ? "ja" : "zh-Hans") as CFLocale
            let t = CFStringTokenizerCreate(nil, cf, CFRangeMake(0, CFStringGetLength(cf)), 0, loc)
            var parts: [String] = []
            while CFStringTokenizerAdvanceToNextToken(t) != [] {
                if let a = CFStringTokenizerCopyCurrentTokenAttribute(t, kCFStringTokenizerAttributeLatinTranscription) as? String { parts.append(a) }
                else { let r = CFStringTokenizerGetCurrentTokenRange(t); parts.append((s as NSString).substring(with: NSRange(location: r.location, length: r.length))) }
            }
            out = parts.joined(separator: " ")
        } else {
            out = s.applyingTransform(.toLatin, reverse: false) ?? s
            if out == s { return "" }
        }
        // drop CJK / full-width punctuation, collapse spaces
        out = String(String.UnicodeScalarView(out.unicodeScalars.filter {
            !((0x3000...0x303F).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) || (0x2018...0x201F).contains($0.value) || $0.value == 0x2026)
        }))
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Colours of the playing album's cover (Spotify only: Music.app gives raw artwork data, not a URL). The URL comes from the
    /// player, so only Spotify's own image host is fetched.
    static func fetchPalette(app: String, done: @escaping ([NSColor]) -> Void) {
        guard app == "Spotify",
              let str = NSAppleScript(source: "tell application \"Spotify\" to return artwork url of current track")?.executeAndReturnError(nil).stringValue,
              let url = URL(string: str), url.scheme == "https", url.host?.hasSuffix("scdn.co") == true else { return }
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 10)) { d, _, _ in
            guard let d, let p = palette(from: d) else { return }
            DispatchQueue.main.async { done(p) }
        }.resume()
    }

    /// Up to 3 vivid, distinct hues from a 32x32 downsample, pushed bright enough to read on a dark wallpaper.
    /// Grey covers give one near-white colour.
    static func palette(from data: Data) -> [NSColor]? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        var w = [Double](repeating: 0, count: 12), hue = w, sat = w
        for p in stride(from: 0, to: px.count, by: 4) {
            var h: CGFloat = 0, sa: CGFloat = 0, b: CGFloat = 0
            NSColor(srgbRed: CGFloat(px[p]) / 255, green: CGFloat(px[p + 1]) / 255, blue: CGFloat(px[p + 2]) / 255, alpha: 1)
                .getHue(&h, saturation: &sa, brightness: &b, alpha: nil)
            guard sa > 0.25, b > 0.25 else { continue }
            let wt = Double(sa * b), bin = min(11, Int(h * 12))
            w[bin] += wt; hue[bin] += wt * Double(h); sat[bin] += wt * Double(sa)
        }
        guard let top = w.max(), top > 0 else { return [NSColor(white: 0.92, alpha: 1)] }
        var chosen: [Int] = []
        for b in w.indices.sorted(by: { w[$0] > w[$1] }) where w[b] >= top * 0.12 && chosen.count < 3 {
            if chosen.allSatisfy({ min(abs($0 - b), 12 - abs($0 - b)) > 1 }) { chosen.append(b) }  // skip neighbours of a pick
        }
        return chosen.map { NSColor(hue: CGFloat(hue[$0] / w[$0]), saturation: CGFloat(min(1, max(0.55, sat[$0] / w[$0]))), brightness: 0.95, alpha: 1) }
    }

    private static var posScripts: [String: NSAppleScript] = [:]
    /// Where the player really is right now, in seconds. nil if it is not running or does not answer.
    static func position(of app: String) -> Double? {
        let bid = app == "Spotify" ? "com.spotify.client" : "com.apple.Music"
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty else { return nil }  // never launch it
        let script = posScripts[app] ?? NSAppleScript(source: "tell application \"\(app)\" to return (player position as text)")
        posScripts[app] = script
        guard let txt = script?.executeAndReturnError(nil).stringValue else { return nil }
        return Double(txt.replacingOccurrences(of: ",", with: "."))
    }

    func redraw() { schedule(force: true) }

    /// Parses lrclib's `lyricsfile` (a small YAML doc: lines[] with text, start_ms and chunks[] of text + start_ms).
    static func parseFile(_ y: String) -> Track? {
        var tr = Track(lines: [], words: [])
        var text: String?, start = 0.0, end = 0.0, chunks: [(String, Double)] = [], pending: String?
        var inLines = false
        func unq(_ sub: Substring) -> String {
            var t = sub.trimmingCharacters(in: .whitespaces)
            if t.count >= 2, let f = t.first, f == t.last, f == "\"" || f == "'" {
                t = String(t.dropFirst().dropLast())
                t = f == "'" ? t.replacingOccurrences(of: "''", with: "'")
                             : t.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            }
            return t
        }
        func ms(_ sub: Substring) -> Double { (Double(sub.trimmingCharacters(in: .whitespaces)) ?? 0) / 1000 }
        func flush() {
            defer { text = nil; chunks = []; pending = nil; end = 0 }
            guard let t = text, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            tr.lines.append((start, t))
            let times = wordTimes(t, chunks)
            tr.words.append(times.isEmpty ? [] : times + [end > times[times.count - 1] ? end : times[times.count - 1] + 1.0])
        }
        for raw in y.split(separator: "\n") {
            let l = String(raw)
            if l.hasPrefix("lines:") { inLines = true; continue }
            guard inLines else { continue }
            if l.hasPrefix("- text:") { flush(); text = unq(l.dropFirst(7)); continue }
            if l.hasPrefix("  start_ms:") { start = ms(l.dropFirst(11)); continue }
            if l.hasPrefix("  end_ms:") { end = ms(l.dropFirst(9)); continue }
            if l.hasPrefix("  - text:") { pending = unq(l.dropFirst(9)); continue }
            if l.hasPrefix("    start_ms:"), let c = pending { chunks.append((c, ms(l.dropFirst(13)))); pending = nil }
        }
        flush()
        return tr.lines.isEmpty ? nil : tr
    }

    /// Time each space-separated word of `text` is sung: the start of the chunk (word or syllable) its first letter falls in.
    static func wordTimes(_ text: String, _ chunks: [(String, Double)]) -> [Double] {
        let ns = text as NSString
        var pos = 0
        var marks: [(Int, Double)] = []
        for (c, t) in chunks {
            let cc = c.trimmingCharacters(in: .whitespaces)
            if cc.isEmpty { continue }
            let r = ns.range(of: cc, options: [], range: NSRange(location: pos, length: ns.length - pos))
            guard r.location != NSNotFound else { return [] }
            marks.append((r.location, t)); pos = r.location + r.length
        }
        guard !marks.isEmpty else { return [] }
        var out: [Double] = []
        for t in lyricTokens(text) { out.append(marks.last { $0.0 <= t.at }?.1 ?? marks[0].1) }
        return out
    }

    static func parse(_ lrc: String) -> [Line] {
        let re = try! NSRegularExpression(pattern: #"^\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)$"#)
        var out: [Line] = []
        for sub in lrc.split(separator: "\n") {
            let l = String(sub)
            guard let m = re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)),
                  let a = Range(m.range(at: 1), in: l), let b = Range(m.range(at: 2), in: l), let c = Range(m.range(at: 3), in: l),
                  let min = Double(l[a]), let sec = Double(l[b]) else { continue }
            out.append((min * 60 + sec, String(l[c])))
        }
        return out.sorted { $0.t < $1.t }
    }

    /// Music.app does not put the position in its notification; ask it once per event.
    static func musicPosition() -> Double {
        let s = NSAppleScript(source: "tell application \"Music\" to return (player position as text)")
        let txt = s?.executeAndReturnError(nil).stringValue?.replacingOccurrences(of: ",", with: ".")
        return Double(txt ?? "") ?? 0
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let d = UserDefaults.standard
    var windows: [WallpaperWindow] = []
    var current: Item?
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let lyrics = Lyrics()
    let lockOverlay = LockOverlay()
    var locked = false { didSet {
        guard locked != oldValue else { return }
        if locked && flag("lockLyrics", true) { lockOverlay.show() } else { lockOverlay.hide() }
    } }
    var asleep = false
    var powerSrc: CFRunLoopSource?

    func flag(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }

    func applicationDidFinishLaunching(_ n: Notification) {
        status.button?.image = NSImage(systemSymbolName: "play.rectangle.fill", accessibilityDescription: "Driftlight")
        let m = NSMenu(); m.delegate = self; status.menu = m

        let ws = NSWorkspace.shared.notificationCenter
        for (name, v) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.asleep = v; self?.refresh() }
        }
        for (name, v) in [(NSWorkspace.sessionDidResignActiveNotification, true), (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.locked = v; self?.refresh() }
        }
        let dnc = DistributedNotificationCenter.default()
        for (name, v) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in self?.locked = v; self?.refresh() }
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.rebuild() }
        powerSrc = IOPSNotificationCreateRunLoopSource({ ctx in
            let me = Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { me.refresh() }
        }, Unmanaged.passUnretained(self).toOpaque()).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), powerSrc, .defaultMode)

        lyrics.romanize = flag("roman", true)
        lyrics.onPalette = { LyricStage.palette = $0 }
        lyrics.onLine = { [weak self] c, nx, d, r in
            self?.windows.forEach { $0.setLyric(c, nx, d, r) }
            self?.lockOverlay.setLyric(c, nx)
        }
        if flag("lyrics", true) { lyrics.start(); lyrics.syncNow() }

        if CommandLine.arguments.contains("--test-lock") {  // show the lock overlay now, to check the SkyLight path without locking
            lockOverlay.setLyric("lock screen overlay test", "second line")
            lockOverlay.show()
            print("lock overlay delegated:", !lockOverlay.failed); fflush(stdout)
        }
        let all = Library.items()
        let saved = d.string(forKey: "current")
        current = all.first { $0.dir.lastPathComponent == saved } ?? all.first
        rebuild()
        if let c = current, flag("lockStill", true) { setLockStill(c) }  // was only done on menu pick, so a fresh launch never set it
    }

    func rebuild() {
        windows.forEach { $0.close() }
        windows = NSScreen.screens.map(WallpaperWindow.init)
        if let c = current { windows.forEach { $0.show(c) } }
        refresh()
    }

    func onBattery() -> Bool {
        let s = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return (IOPSGetProvidingPowerSourceType(s)?.takeRetainedValue() as String?) == "Battery Power"
    }

    /// The one place that decides play vs pause. Paused = decoder idle, ~0 CPU.
    func refresh() {
        let ok = !locked && !asleep && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && !(flag("pauseOnBattery", false) && onBattery())
        windows.forEach { $0.setPlaying(ok) }  // no occlusion gating: Space switches flip it and caused random pauses
    }

    func select(_ it: Item) {
        current = it; d.set(it.dir.lastPathComponent, forKey: "current")
        windows.forEach { $0.show(it) }
        refresh()
        if flag("lockStill", true) { setLockStill(it) }
    }

    /// macOS lock screen shows the system desktop picture, so give it a still frame of the wallpaper.
    func setLockStill(_ it: Item) {
        Task { @MainActor in
            var url: URL?
            if it.type == "video" {
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: it.fileURL))
                g.appliesPreferredTrackTransform = true
                if let r = try? await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)),
                   let png = NSBitmapImageRep(cgImage: r.image).representation(using: .png, properties: [:]) {
                    let u = Library.support.appendingPathComponent("still-\(it.dir.lastPathComponent).png")
                    if (try? png.write(to: u)) != nil { url = u }
                }
            } else {
                url = ["preview.jpg", "preview.png", "preview.jpeg"].map { it.dir.appendingPathComponent($0) }
                    .first { FileManager.default.fileExists(atPath: $0.path) }
            }
            guard let url else { return }
            for s in NSScreen.screens {
                do { try NSWorkspace.shared.setDesktopImageURL(url, for: s, options: [:]) }
                catch { NSLog("Driftlight: setting lock screen still failed: %@", "\(error)") }
            }
        }
    }

    // MARK: menu
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let all = Library.items()
        if all.isEmpty { menu.addItem(withTitle: "No wallpapers yet", action: nil, keyEquivalent: "").isEnabled = false }
        for it in all {
            let mi = NSMenuItem(title: it.title, action: #selector(pick(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = it.dir.lastPathComponent
            mi.state = it.dir == current?.dir ? .on : .off
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        toggle(menu, "Pause on battery power", "pauseOnBattery", false)
        toggle(menu, "Show lyrics", "lyrics", true)
        toggle(menu, "Romanize lyrics (pinyin, romaji)", "roman", true)
        toggle(menu, "Lyrics on lock screen", "lockLyrics", true)
        toggle(menu, "Lock screen shows still frame", "lockStill", true)
        let login = NSMenuItem(title: "Launch at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        for (t, a) in [("Import Wallpaper Engine folder…", #selector(importWE)), ("Open library folder", #selector(openLib))] {
            let mi = NSMenuItem(title: t, action: a, keyEquivalent: ""); mi.target = self; menu.addItem(mi)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    func toggle(_ menu: NSMenu, _ title: String, _ key: String, _ def: Bool) {
        let mi = NSMenuItem(title: title, action: #selector(flip(_:)), keyEquivalent: "")
        mi.target = self; mi.representedObject = key; mi.state = flag(key, def) ? .on : .off
        menu.addItem(mi)
    }

    @objc func pick(_ s: NSMenuItem) {
        if let it = Library.items().first(where: { $0.dir.lastPathComponent == s.representedObject as? String }) { select(it) }
    }
    @objc func flip(_ s: NSMenuItem) {
        guard let k = s.representedObject as? String else { return }
        let def = k != "pauseOnBattery"
        d.set(!flag(k, def), forKey: k)
        if k == "lyrics" { if flag(k, def) { lyrics.start(); lyrics.syncNow() } else { lyrics.stop() } }
        if k == "roman" { lyrics.romanize = flag(k, def); lyrics.redraw() }
        if k == "lockStill", flag(k, def), let c = current { setLockStill(c) }
        refresh()
    }
    @objc func toggleLogin() {
        let s = SMAppService.mainApp
        if s.status == .enabled { try? s.unregister() } else { try? s.register() }
    }
    @objc func openLib() { NSWorkspace.shared.open(Library.root) }
    @objc func importWE() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = "Pick the Wallpaper Engine workshop folder (…/workshop/content/431960) or one wallpaper folder"
        guard p.runModal() == .OK, let u = p.url else { return }
        let r = Library.importWE(from: u)
        let a = NSAlert()
        a.messageText = "Imported \(r.copied), skipped \(r.skipped)"
        a.informativeText = "Only video and web wallpapers work. Scene and application types are skipped."
        a.runModal()
        if current == nil { current = Library.items().first; if let c = current { windows.forEach { $0.show(c) }; refresh() } }
    }
}

// MARK: - entry

let args = CommandLine.arguments
if args.count > 2, args[1] == "--import" {
    let r = Library.importWE(from: URL(fileURLWithPath: args[2]))
    print("imported \(r.copied), skipped \(r.skipped)")
    exit(0)
}
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
