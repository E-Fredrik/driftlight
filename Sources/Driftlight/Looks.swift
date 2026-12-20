import AppKit
import QuartzCore
import CoreImage

// MARK: - Lyric looks
// Whole-scene lyric styles (inspired by kinetic lyric videos): each look has its own backdrop and its own way of showing the
// words as they are sung. `classic` is the original LyricStage. Looks draw on a floating card, over the whole screen, or as
// bare text over the wallpaper. Everything is Core Animation with begin times, so nothing runs between line changes.

enum Look: String, CaseIterable {
    case classic, letters, frame, echo, flow, page, tiles, pop, neon, marquee, tunnel, karaoke, cutout, rhyme, comic, terminal, subtitle, depth
    var title: String {
        switch self {
        case .classic: return "Classic"
        case .letters: return "Giant letters"
        case .frame: return "Framed word"
        case .echo: return "Echo stack"
        case .flow: return "Bold flow"
        case .page: return "Paper page"
        case .tiles: return "Repeat tiles"
        case .pop: return "Colour pop"
        case .neon: return "Neon sign"
        case .marquee: return "Marquee"
        case .tunnel: return "Tunnel"
        case .karaoke: return "Karaoke bar"
        case .cutout: return "Cover cut letters"
        case .rhyme: return "Rhyme colours"
        case .comic: return "Comic bubble"
        case .terminal: return "Terminal"
        case .subtitle: return "Subtitle bar"
        case .depth: return "Depth of field"
        }
    }
}

enum Backdrop: String, CaseIterable {
    case wallpaper, card, takeover
    var title: String {
        switch self {
        case .wallpaper: return "Text over the wallpaper"
        case .card: return "Floating card"
        case .takeover: return "Full screen takeover"
        }
    }
}

struct LookContext {
    var size: CGSize
    var insets: NSEdgeInsets
    var scale: CGFloat
    var mode: Backdrop
    var accent: NSColor
    var palette: [NSColor]
    var reduce: Bool
    var history: [String]  // earlier lines of the song, oldest first, not including the current one
    var cover: CGImage?    // the playing song's album art, when known
}

final class LookScene {
    let host = CALayer()
    private var card: CALayer?, clip: CALayer?
    private var cardKey = ""
    private var line: CALayer?, prev: CALayer?
    private var lastBlock: CGFloat = 0
    private var last: (Look, LookContext, String, String, [Double])?

    // state of the line being built
    private var area = CGRect.zero, u: CGFloat = 0
    private var ink = NSColor.white, accent = NSColor.white, palette: [NSColor] = []
    private var mode = Backdrop.card, scale: CGFloat = 2, reduce = false, quiet = false
    private var cover: CGImage?, curLook = Look.classic, lastFlash: CFTimeInterval = 0
    private var words: [String] = [], d: [Double] = [], born: CFTimeInterval = 0

    private static let popBase: [NSColor] = [
        NSColor(srgbRed: 1.0, green: 0.16, blue: 0.27, alpha: 1), NSColor(srgbRed: 0.10, green: 0.18, blue: 1.0, alpha: 1),
        NSColor(srgbRed: 0.93, green: 1.0, blue: 0.0, alpha: 1), NSColor(srgbRed: 1.0, green: 0.35, blue: 0.75, alpha: 1),
        NSColor(srgbRed: 0.10, green: 0.85, blue: 0.60, alpha: 1), NSColor(srgbRed: 1.0, green: 0.55, blue: 0.10, alpha: 1)]
    private static let lime = NSColor(srgbRed: 0.93, green: 1.0, blue: 0.0, alpha: 1)

    // MARK: entry points

    func show(_ look: Look, _ c: LookContext, _ cur: String, _ next: String, _ delays: [Double], born: CFTimeInterval, quiet: Bool = false) {
        let toks = lyricTokens(cur)
        guard look != .classic, !toks.isEmpty, c.size.width > 100 else { hide(); return }
        last = (look, c, cur, next, delays)
        let eff: Backdrop = look == .subtitle ? .wallpaper : c.mode  // the subtitle bar is always a bar over the wallpaper
        self.born = born; scale = c.scale; reduce = c.reduce; mode = eff; accent = c.accent; palette = c.palette; self.quiet = quiet
        cover = c.cover; curLook = look

        let ins = c.insets
        let availW = c.size.width - ins.left - ins.right, availH = c.size.height - ins.top - ins.bottom
        switch eff {
        case .takeover: area = CGRect(origin: .zero, size: c.size)
        case .card:
            let h = max(220, min(availH * 0.7, availW * 0.6 / 1.6))
            area = CGRect(x: ins.left + (availW - h * 1.6) / 2, y: ins.bottom + (availH - h) / 2, width: h * 1.6, height: h)
        case .wallpaper:
            area = look == .subtitle ? CGRect(x: ins.left + availW * 0.12, y: ins.bottom + availH * 0.05, width: availW * 0.76, height: max(availH * 0.2, 120))
                                     : CGRect(x: ins.left + availW * 0.1, y: ins.bottom + availH * 0.2, width: availW * 0.8, height: availH * 0.6)
        }
        u = area.height
        words = toks.map { $0.text }
        d = delays.count == words.count + 1 ? delays : (0...words.count).map { Double($0) * 0.45 }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let key = "\(look.rawValue)|\(eff.rawValue)|\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))"
        if card == nil || key != cardKey { buildCard(look); cardKey = key }
        ink = inkColor(look)
        let old = line
        let g = CALayer()
        g.frame = CGRect(origin: .zero, size: area.size)
        if eff == .wallpaper && look != .subtitle {
            g.shadowColor = NSColor.black.cgColor; g.shadowOpacity = 0.55; g.shadowRadius = u * 0.02; g.shadowOffset = CGSize(width: 0, height: -2)
        }
        var block: CGFloat = 0
        switch look {
        case .letters: buildLetters(g)
        case .frame: buildFrame(g)
        case .echo: buildEcho(g)
        case .flow: block = buildFlow(g)
        case .page: buildPage(g, c.history, next)
        case .tiles: buildTiles(g)
        case .pop: buildPop(g)
        case .neon: buildNeon(g)
        case .marquee: buildMarquee(g, next)
        case .tunnel: buildTunnel(g)
        case .karaoke: buildMarquee(g, next, karaoke: true)
        case .cutout: buildCutout(g)
        case .rhyme: block = buildRhyme(g, c.history)
        case .comic: buildComic(g, next)
        case .terminal: buildTerminal(g, c.history)
        case .subtitle: buildSubtitle(g)
        case .depth: buildDepth(g)
        case .classic: break
        }
        clip?.addSublayer(g)
        CATransaction.commit()

        if let old {
            if quiet { old.removeFromSuperlayer() }
            else if look == .flow {  // the old line drifts up and stays as a faint ghost above the new one
                if let p = prev { fade(p, 0.25) }
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.35)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                old.position.y += (block + lastBlock) / 2 + u * 0.03
                old.opacity = 0.14
                CATransaction.commit()
                prev = old
            } else { fade(old, 0.12) }
        }
        if look == .flow { lastBlock = block }
        line = g
    }

    /// A beat from the audio tap: Colour pop flashes (a faint white wash, or a small kick of the text over the wallpaper).
    /// At most about 2.5 a second and faint, for photosensitivity; off with Reduce Motion.
    func beat() {
        guard curLook == .pop, !reduce, let clip, let g = line else { return }
        let now = CACurrentMediaTime()
        guard now - lastFlash > 0.4 else { return }
        lastFlash = now
        if mode == .wallpaper {
            let k = CABasicAnimation(keyPath: "transform.scale")
            k.isAdditive = true; k.fromValue = 0.05; k.toValue = 0; k.duration = 0.2; k.timingFunction = CAMediaTimingFunction(name: .easeOut)
            g.add(k, forKey: "kick")
            return
        }
        let f = CALayer()
        f.frame = clip.bounds; f.backgroundColor = NSColor.white.cgColor; f.opacity = 0
        clip.addSublayer(f)
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0.14; a.toValue = 0; a.duration = 0.2; a.beginTime = now
        f.add(a, forKey: "flash")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { f.removeFromSuperlayer() }
    }

    func hide() {
        guard let c = card else { return }
        card = nil; clip = nil; line = nil; prev = nil; cardKey = ""; last = nil
        fade(c, 0.3)
    }

    /// The clock was corrected mid-line: rebuild the current line's timing without replaying the entrance.
    func retime(_ delays: [Double]) {
        guard let l = last, card != nil else { return }
        show(l.0, l.1, l.2, l.3, delays, born: CACurrentMediaTime(), quiet: true)
    }

    private func fade(_ l: CALayer, _ dur: Double) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(dur)
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.opacity = 0
        CATransaction.commit()
    }

    // MARK: card and backdrops

    private func buildCard(_ look: Look) {
        if let old = card { fade(old, 0.2) }
        prev = nil; line = nil
        let card = CALayer()
        card.frame = area
        let clip = CALayer()
        clip.frame = card.bounds
        let radius = mode == .card ? u * 0.06 : 0
        clip.cornerRadius = radius
        clip.masksToBounds = mode != .wallpaper
        if mode == .card {
            card.shadowColor = NSColor.black.cgColor; card.shadowOpacity = 0.5; card.shadowRadius = u * 0.07
            card.shadowOffset = CGSize(width: 0, height: -u * 0.03)
            card.shadowPath = CGPath(roundedRect: card.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        if mode != .wallpaper || look == .subtitle, let bg = background(look) { bg.frame = clip.bounds; clip.addSublayer(bg) }
        card.addSublayer(clip)
        host.addSublayer(card)
        self.card = card; self.clip = clip
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.25
        card.add(a, forKey: "in")
        if !reduce && mode == .card {
            let s = CASpringAnimation(keyPath: "transform.scale"); s.fromValue = 0.93; s.toValue = 1
            s.damping = 14; s.stiffness = 200; s.mass = 1; s.duration = s.settlingDuration
            card.add(s, forKey: "pop")
        }
    }

    private func background(_ look: Look) -> CALayer? {
        func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CALayer {
            let l = CALayer(); l.backgroundColor = NSColor(srgbRed: r, green: g, blue: b, alpha: 1).cgColor; return l
        }
        func gradient(_ colors: [NSColor], radial: Bool) -> CALayer {
            let l = CAGradientLayer()
            l.colors = colors.map { $0.cgColor }
            if radial { l.type = .radial; l.startPoint = CGPoint(x: 0.5, y: 0.5); l.endPoint = CGPoint(x: 1, y: 1) }
            else { l.startPoint = CGPoint(x: 0.5, y: 1); l.endPoint = CGPoint(x: 0.5, y: 0) }
            return l
        }
        switch look {
        case .letters: return solid(0.90, 1.0, 0.0)
        case .frame: return solid(0.12, 0.10, 1.0)
        case .echo: return gradient([NSColor(srgbRed: 0.02, green: 0.02, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.08, green: 0.02, blue: 0.10, alpha: 1)], radial: false)
        case .flow: return solid(1, 1, 1)
        case .page: return solid(0.95, 0.93, 0.88)
        case .tiles: return solid(0.93, 0.93, 0.94)
        case .neon: return solid(0.03, 0.03, 0.05)
        case .marquee: return solid(0.05, 0.05, 0.07)
        case .tunnel: return gradient([NSColor(srgbRed: 0.12, green: 0.11, blue: 0.22, alpha: 1), .black], radial: true)
        case .karaoke: return solid(0.08, 0.04, 0.14)
        case .cutout: return solid(0.07, 0.07, 0.09)
        case .rhyme: return solid(0.05, 0.06, 0.12)
        case .terminal: return solid(0.02, 0.05, 0.03)
        case .depth: return gradient([NSColor(srgbRed: 0.10, green: 0.10, blue: 0.14, alpha: 1), NSColor(srgbRed: 0.02, green: 0.02, blue: 0.04, alpha: 1)], radial: true)
        case .subtitle:
            let l = CALayer(); l.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor; l.cornerRadius = u * 0.18; return l
        case .comic:
            let l = solid(1.0, 0.88, 0.35)
            let dots = CAReplicatorLayer()
            let step = u * 0.06
            dots.instanceCount = Int(area.width / step) + 2
            dots.instanceTransform = CATransform3DMakeTranslation(step, 0, 0)
            let col = CAReplicatorLayer()
            col.instanceCount = Int(area.height / step) + 2
            col.instanceTransform = CATransform3DMakeTranslation(0, step, 0)
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: step * 0.42, height: step * 0.42); dot.cornerRadius = step * 0.21
            dot.position = CGPoint(x: step / 2, y: step / 2); dot.backgroundColor = NSColor(srgbRed: 0.9, green: 0.5, blue: 0.1, alpha: 0.35).cgColor
            dots.addSublayer(dot); col.addSublayer(dots); l.addSublayer(col)
            return l
        case .pop, .classic: return nil
        }
    }

    private func inkColor(_ look: Look) -> NSColor {
        if mode == .wallpaper { return .white }
        switch look {
        case .letters, .flow, .tiles: return NSColor(white: 0.06, alpha: 1)
        case .page: return NSColor(srgbRed: 0.17, green: 0.15, blue: 0.13, alpha: 1)
        case .terminal: return NSColor(srgbRed: 0.35, green: 1.0, blue: 0.5, alpha: 1)
        case .comic: return NSColor(white: 0.06, alpha: 1)
        default: return .white
        }
    }

    // MARK: timing and drawing helpers

    private func start(_ i: Int) -> Double { max(0, d[i] - 0.05) }
    private func end(_ i: Int) -> Double {
        if i >= words.count - 1 { return max(d[words.count], start(i) + 0.4) + 120 }
        return max(start(i + 1), start(i) + 0.1)
    }
    /// A word that is already over (the clock was corrected and the line rebuilt): transient looks skip it.
    private func done(_ i: Int) -> Bool { i < words.count - 1 && d[i + 1] <= 0 }
    private func spoken(_ i: Int, chars: Int) -> Double { min(end(i) - start(i), 0.12 + 0.11 * Double(chars)) }

    private struct Txt { let l: LyricText; let w: CGFloat; let h: CGFloat }
    private func font(_ size: CGFloat, _ weight: NSFont.Weight, _ serif: Bool, _ mono: Bool = false) -> NSFont {
        if mono { return NSFont.monospacedSystemFont(ofSize: size, weight: weight) }
        var f = NSFont.systemFont(ofSize: size, weight: weight)
        if serif, let dsc = f.fontDescriptor.withDesign(.serif), let r = NSFont(descriptor: dsc, size: size) { f = r }
        return f
    }
    private func measure(_ s: String, _ size: CGFloat, weight: NSFont.Weight = .heavy, serif: Bool = false, mono: Bool = false) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font(size, weight, serif, mono)]).width) + 2
    }
    private func fit(_ s: String, _ size: CGFloat, maxW: CGFloat, weight: NSFont.Weight = .heavy, serif: Bool = false) -> CGFloat {
        let w = measure(s, size, weight: weight, serif: serif)
        return w > maxW ? max(size * maxW / w, 8) : size
    }
    private func txt(_ s: String, _ size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .heavy, serif: Bool = false,
                     outline: NSColor? = nil, outlineWidth: CGFloat = 3, mono: Bool = false) -> Txt {
        var attrs: [NSAttributedString.Key: Any] = [.font: font(size, weight, serif, mono), .foregroundColor: color]
        if let o = outline { attrs[.strokeColor] = o; attrs[.strokeWidth] = outlineWidth }
        let a = NSAttributedString(string: s, attributes: attrs)
        let sz = a.size()
        let w = ceil(sz.width) + 2, h = ceil(sz.height)
        return Txt(l: LyricText(a, box: CGRect(x: 0, y: 0, width: w, height: h), align: .center, scale: scale), w: w, h: h)
    }
    private func place(_ t: Txt, _ x: CGFloat, _ y: CGFloat, in g: CALayer) { t.l.position = CGPoint(x: x, y: y); g.addSublayer(t.l) }

    /// Visible only from `s` to `e` seconds after the line was born.
    private func window(_ l: CALayer, _ s: Double, _ e: Double, flicker: Bool = false) {
        l.opacity = 0
        let dur = max(e - s, 0.03)
        let a = CAKeyframeAnimation(keyPath: "opacity")
        if flicker && !reduce {
            let raw = [0.0, 0.04, 0.08, 0.12, 0.18].map { min($0, dur * 0.45) }
            a.values = [0.0, 1.0, 0.25, 1.0, 0.7, 1.0]
            a.keyTimes = (raw + [dur]).map { NSNumber(value: $0 / dur) }
        } else { a.values = [1.0, 1.0]; a.keyTimes = [0, 1] }
        a.duration = dur; a.beginTime = born + s
        l.add(a, forKey: "win")
    }
    /// Hidden until `s`, then stays.
    private func appear(_ l: CALayer, _ s: Double) {
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.05
        a.beginTime = born + s; a.fillMode = .backwards
        l.add(a, forKey: "appear")
    }
    private func spring(_ l: CALayer, _ path: String, from: Double, to: Double, at s: Double, additive: Bool = false, damping: CGFloat = 13, stiffness: CGFloat = 240) {
        guard !reduce else { return }
        let a = CASpringAnimation(keyPath: path)
        a.fromValue = from; a.toValue = to; a.damping = damping; a.stiffness = stiffness; a.mass = 1; a.isAdditive = additive
        a.duration = a.settlingDuration; a.beginTime = born + s; a.fillMode = .backwards
        l.add(a, forKey: "\(path)@\(s)")
    }
    /// Starts `from` away from rest and eases to it.
    private func slide(_ l: CALayer, _ path: String, from: CGFloat, at s: Double, dur: Double = 0.22) {
        guard !reduce else { return }
        let a = CABasicAnimation(keyPath: path); a.isAdditive = true; a.fromValue = from; a.toValue = 0; a.duration = dur
        a.timingFunction = CAMediaTimingFunction(name: .easeOut); a.beginTime = born + s; a.fillMode = .backwards
        l.add(a, forKey: "\(path)@\(s)")
    }

    private func luminance(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB) ?? c
        return 0.299 * s.redComponent + 0.587 * s.greenComponent + 0.114 * s.blueComponent
    }
    private func second(_ fallback: NSColor) -> NSColor { palette.count > 1 ? palette[1] : fallback }

    // MARK: looks

    /// One huge letter at a time, spelled out as the word is sung, the word small underneath.
    private func buildLetters(_ g: CALayer) {
        let cx = area.width / 2
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let chars = words[i].filter { !$0.isWhitespace }.map { String($0) }
            guard !chars.isEmpty else { continue }
            let small = txt(words[i], fit(words[i], u * 0.06, maxW: area.width * 0.7, weight: .bold), ink, weight: .bold)
            place(small, cx, u * 0.12, in: g); window(small.l, s, e)
            let m = chars.count, sp = spoken(i, chars: m) / Double(m)
            for (j, ch) in chars.enumerated() {
                let t = txt(ch, u * 0.62, ink)
                place(t, cx, u * 0.55, in: g)
                let ls = s + Double(j) * sp
                window(t.l, ls, j == m - 1 ? e : ls + sp)
                spring(t.l, "transform.scale", from: 0.55, to: 1, at: ls, damping: 11, stiffness: 320)
            }
        }
    }

    /// The word sits inside nested outline frames and drops in with a vertical smear.
    private func buildFrame(_ g: CALayer) {
        let cx = area.width / 2, cy = u * 0.46
        let fw = area.width * 0.6, fh = u * 0.44
        var frames: [CAShapeLayer] = []
        for (k, alpha) in [0.95, 0.5, 0.25].enumerated() {
            let f = CAShapeLayer()
            let inset = CGFloat(k) * u * 0.05
            f.path = CGPath(roundedRect: CGRect(x: -fw / 2 - inset, y: -fh / 2 - inset, width: fw + 2 * inset, height: fh + 2 * inset),
                            cornerWidth: u * 0.03, cornerHeight: u * 0.03, transform: nil)
            f.fillColor = nil; f.strokeColor = ink.withAlphaComponent(alpha).cgColor; f.lineWidth = u * 0.008
            f.position = CGPoint(x: cx, y: cy)
            g.addSublayer(f); frames.append(f)
        }
        let drop = u * 0.22
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            for (k, f) in frames.enumerated() { spring(f, "transform.scale", from: 1 + 0.05 * Double(k + 1), to: 1, at: s, damping: 12, stiffness: 200) }
            let size = fit(words[i], u * 0.17, maxW: fw * 0.86)
            let col = i % 3 == 2 ? accent : ink
            if !reduce {
                for t in 1...4 {  // smear: faint copies trailing above
                    let tr = txt(words[i], size, col)
                    place(tr, cx, cy, in: g)
                    tr.l.opacity = 0
                    let pos = CABasicAnimation(keyPath: "position.y")
                    pos.isAdditive = true; pos.fromValue = drop + CGFloat(t) * u * 0.05; pos.toValue = 0
                    let op = CABasicAnimation(keyPath: "opacity"); op.fromValue = 0.42 - 0.08 * Double(t); op.toValue = 0
                    let grp = CAAnimationGroup()
                    grp.animations = [pos, op]; grp.duration = 0.2; grp.beginTime = born + s
                    grp.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    tr.l.add(grp, forKey: "smear")
                }
            }
            let main = txt(words[i], size, col)
            place(main, cx, cy, in: g); window(main.l, s, e)
            slide(main.l, "position.y", from: drop, at: s, dur: 0.2)
            let up = words[(i + 1)...].prefix(2).joined(separator: " ")
            if !up.isEmpty {
                let t = txt(up, fit(up, u * 0.045, maxW: fw), ink.withAlphaComponent(0.6), weight: .bold)
                place(t, cx, u * 0.9, in: g); window(t.l, s, e)
            }
        }
    }

    /// The word repeats above and below as fading ghosts, with glow bars rising behind.
    private func buildEcho(_ g: CALayer) {
        let cx = area.width / 2, cy = u * 0.56
        let glow = CAGradientLayer()
        glow.frame = CGRect(x: 0, y: 0, width: area.width, height: u * 0.65)
        glow.colors = [accent.withAlphaComponent(0.5).cgColor, accent.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0); glow.endPoint = CGPoint(x: 0.5, y: 1)
        glow.opacity = 0.6
        g.addSublayer(glow)
        let bw = area.width * 0.035, spacing = area.width * 0.062
        var bars: [CALayer] = []
        for b in 0..<9 {
            let bar = CAGradientLayer()
            let h = u * CGFloat.random(in: 0.25...0.55)
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.bounds = CGRect(x: 0, y: 0, width: bw, height: h)
            bar.position = CGPoint(x: cx + CGFloat(b - 4) * spacing, y: 0)
            let c = b % 2 == 0 ? accent : second(.systemPink)
            bar.colors = [c.withAlphaComponent(0.9).cgColor, c.withAlphaComponent(0).cgColor]
            bar.startPoint = CGPoint(x: 0.5, y: 0); bar.endPoint = CGPoint(x: 0.5, y: 1)
            bar.cornerRadius = bw / 2
            g.addSublayer(bar); bars.append(bar)
        }
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            for (b, bar) in bars.enumerated() { spring(bar, "transform.scale.y", from: 0.2, to: 1, at: s + Double(b) * 0.012, damping: 10, stiffness: 180) }
            if !reduce {
                let p = CABasicAnimation(keyPath: "opacity"); p.fromValue = 1.0; p.toValue = 0.6; p.duration = 0.4; p.beginTime = born + s
                glow.add(p, forKey: "pulse@\(s)")
            }
            let size = fit(words[i], u * 0.19, maxW: area.width * 0.82)
            let main = txt(words[i], size, ink)
            place(main, cx, cy, in: g); window(main.l, s, e)
            spring(main.l, "transform.scale", from: 1.3, to: 1, at: s, damping: 12, stiffness: 260)
            for j in 1...2 {
                for dir in [CGFloat(1), -1] {
                    let off = dir * CGFloat(j) * size * 0.82
                    let gh = txt(words[i], size, ink.withAlphaComponent(j == 1 ? 0.5 : 0.22))
                    place(gh, cx, cy + off, in: g)
                    window(gh.l, s + 0.04 * Double(j), e)
                    slide(gh.l, "position.y", from: -off, at: s + 0.03 * Double(j), dur: 0.24)
                }
            }
        }
    }

    private struct Flow { var size: CGFloat; var rows: [[Int]]; var widths: [CGFloat]; var rowW: [CGFloat]; var gap: CGFloat; var lineH: CGFloat; var block: CGFloat }

    /// Flows the words into rows no wider than `maxW`, shrinking the type until the block is no taller than `maxH`.
    private func flowFit(_ size0: CGFloat, maxW: CGFloat, maxH: CGFloat, weight: NSFont.Weight = .heavy, lineK: CGFloat = 1.02) -> Flow {
        var size = size0
        var f = Flow(size: size, rows: [[]], widths: [], rowW: [0], gap: 0, lineH: 0, block: 0)
        for _ in 0..<6 {
            let widths = words.map { measure($0, size, weight: weight) }
            var rows: [[Int]] = [[]], rowW: [CGFloat] = [0]
            let gap = size * 0.26
            for i in words.indices {
                if !rows[rows.count - 1].isEmpty && rowW[rowW.count - 1] + gap + widths[i] > maxW { rows.append([]); rowW.append(0) }
                rowW[rowW.count - 1] += (rows[rows.count - 1].isEmpty ? 0 : gap) + widths[i]
                rows[rows.count - 1].append(i)
            }
            let lineH = size * lineK
            f = Flow(size: size, rows: rows, widths: widths, rowW: rowW, gap: gap, lineH: lineH, block: lineH * CGFloat(rows.count))
            if f.block <= maxH { break }
            size *= 0.82
        }
        return f
    }

    /// Centre of every word: rows left-aligned as one block, or each row centred on `centerX`.
    private func flowSpots(_ f: Flow, centerX: CGFloat? = nil, centerY: CGFloat) -> [CGPoint] {
        var spots = [CGPoint](repeating: .zero, count: words.count)
        let x0 = (area.width - (f.rowW.max() ?? 0)) / 2
        for (r, row) in f.rows.enumerated() {
            var x = centerX.map { $0 - f.rowW[r] / 2 } ?? x0
            let y = centerY + f.block / 2 - f.lineH * (CGFloat(r) + 0.5)
            for i in row { spots[i] = CGPoint(x: x + f.widths[i] / 2, y: y); x += f.widths[i] + f.gap }
        }
        return spots
    }

    /// Huge words fill the page as they are sung, a chip marks the current one, the last line stays as a ghost above.
    /// `colors` gives a colour per word (the rhyme look); `chip` overrides the chip colour.
    private func buildFlow(_ g: CALayer, colors: [NSColor]? = nil, chip chipOverride: NSColor? = nil) -> CGFloat {
        let n = words.joined(separator: " ").utf16.count
        let f = flowFit(u * (n <= 14 ? 0.30 : n <= 28 ? 0.23 : n <= 48 ? 0.18 : 0.14), maxW: area.width * 0.9, maxH: u * 0.8)
        let spots = flowSpots(f, centerY: area.height / 2)
        let chipColor = chipOverride ?? (mode == .wallpaper ? accent.withAlphaComponent(0.45) : Self.lime)
        for i in words.indices where !done(i) {  // chips first so every word is drawn over them
            let chip = CALayer()
            chip.backgroundColor = chipColor.cgColor; chip.cornerRadius = f.size * 0.08
            chip.bounds = CGRect(x: 0, y: 0, width: f.widths[i] + f.size * 0.08, height: f.size * 0.8)
            chip.position = CGPoint(x: spots[i].x, y: spots[i].y + f.size * 0.02)
            g.addSublayer(chip); window(chip, start(i), end(i))
        }
        for i in words.indices {
            let t = txt(words[i], f.size, colors?[i] ?? ink)
            place(t, spots[i].x, spots[i].y, in: g)
            appear(t.l, start(i))
            slide(t.l, "position.y", from: -f.size * 0.25, at: start(i), dur: 0.18)
        }
        return f.block
    }

    /// The song as a page of small serif lines, a highlighter marks each word as it is sung.
    private func buildPage(_ g: CALayer, _ history: [String], _ next: String) {
        let paper = mode != .wallpaper
        let inkP = ink
        let ps = u * 0.062, pitch = ps * 2.1
        let maxW = area.width * 0.86, x0 = area.width * 0.07, cy = u * 0.5
        let hist = Array(history.suffix(7))
        for (r, s) in hist.enumerated() {
            let k = CGFloat(hist.count - r)
            let size = fit(s, ps, maxW: maxW, weight: .regular, serif: true)
            let t = txt(s, size, inkP.withAlphaComponent(max(0.15, 0.62 - 0.07 * k)), weight: .regular, serif: true)
            place(t, x0 + t.w / 2, cy + k * pitch, in: g)
        }
        if !next.isEmpty {
            let size = fit(next, ps, maxW: maxW, weight: .regular, serif: true)
            let t = txt(next, size, inkP.withAlphaComponent(0.35), weight: .regular, serif: true)
            place(t, x0 + t.w / 2, cy - pitch, in: g)
        }
        var cs = ps * 1.4
        let sp = { (s: CGFloat) in s * 0.28 }
        let total = words.reduce(CGFloat(0)) { $0 + measure($1, cs, weight: .medium, serif: true) + sp(cs) }
        if total > maxW { cs *= maxW / total }
        var x = x0
        for i in words.indices {
            let t = txt(words[i], cs, inkP, weight: .medium, serif: true)
            let chip = CALayer()
            chip.backgroundColor = Self.lime.withAlphaComponent(paper ? 0.85 : 0.35).cgColor
            chip.anchorPoint = CGPoint(x: 0, y: 0.5)
            chip.bounds = CGRect(x: 0, y: 0, width: t.w, height: cs * 1.1)
            chip.position = CGPoint(x: x, y: cy)
            g.addSublayer(chip)
            place(t, x + t.w / 2, cy, in: g)
            let s = start(i)
            let a = CABasicAnimation(keyPath: "transform.scale.x"); a.fromValue = 0; a.toValue = 1
            a.duration = max(0.1, spoken(i, chars: words[i].count)); a.beginTime = born + s; a.fillMode = .backwards
            chip.add(a, forKey: "mark")
            x += t.w + sp(cs)
        }
        if !quiet { slide(g, "position.y", from: -pitch, at: 0, dur: 0.35) }
    }

    /// The word repeated across the screen, one tile in colour.
    private func buildTiles(_ g: CALayer) {
        let rowsN = 7, pitch = u * 0.15, cx = area.width / 2, cy = area.height / 2
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let box = CALayer(); box.frame = g.bounds
            g.addSublayer(box); window(box, s, e)
            let size = fit(words[i], u * 0.1, maxW: area.width * 0.4)
            let unit = measure(words[i], size) + measure("   ", size)
            let cnt = max(3, Int(ceil(area.width * 1.1 / unit)))
            let rowText = Array(repeating: words[i], count: cnt).joined(separator: "   ")
            for r in 0..<rowsN where r != rowsN / 2 {
                let t = txt(rowText, size, ink.withAlphaComponent(mode == .wallpaper ? 0.35 : 0.22))
                place(t, cx + (r % 2 == 0 ? unit / 2 : 0), cy + CGFloat(r - rowsN / 2) * pitch, in: box)
                slide(t.l, "position.x", from: (r % 2 == 0 ? -1 : 1) * area.width * 0.08, at: s, dur: min(3, max(0.3, e - s)))
            }
            let cs = fit(words[i], u * 0.2, maxW: area.width * 0.6)
            let big = txt(words[i], cs, .white)
            let chip = CALayer()
            chip.backgroundColor = accent.cgColor; chip.cornerRadius = cs * 0.2
            chip.bounds = CGRect(x: 0, y: 0, width: big.w + cs * 0.5, height: big.h * 0.95)
            chip.position = CGPoint(x: cx, y: cy)
            box.addSublayer(chip)
            place(big, cx, cy, in: box)
            spring(chip, "transform.scale", from: 0.5, to: 1, at: s, damping: 11, stiffness: 300)
            spring(big.l, "transform.scale", from: 0.5, to: 1, at: s, damping: 11, stiffness: 300)
        }
    }

    /// A flat colour per word, the word slams in.
    private func buildPop(_ g: CALayer) {
        let cols = palette + Self.popBase
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let col = cols[i % cols.count]
            var textCol = col
            if mode != .wallpaper {
                let bg = CALayer()
                bg.anchorPoint = CGPoint(x: 0.5, y: 0)
                bg.bounds = CGRect(origin: .zero, size: area.size)
                bg.position = CGPoint(x: area.width / 2, y: 0)
                bg.backgroundColor = col.cgColor
                g.addSublayer(bg); window(bg, s, e)
                if !reduce {
                    let w = CABasicAnimation(keyPath: "transform.scale.y"); w.fromValue = 0; w.toValue = 1; w.duration = 0.12
                    w.timingFunction = CAMediaTimingFunction(name: .easeOut); w.beginTime = born + s; w.fillMode = .backwards
                    bg.add(w, forKey: "wipe")
                }
                textCol = luminance(col) > 0.6 ? NSColor(white: 0.05, alpha: 1) : .white
            }
            let t = txt(words[i], fit(words[i], u * 0.34, maxW: area.width * 0.9), textCol)
            place(t, area.width / 2, area.height / 2, in: g); window(t.l, s, e)
            spring(t.l, "transform.scale", from: 1.4, to: 1, at: s, damping: 12, stiffness: 280)
            slide(t.l, "transform.rotation.z", from: CGFloat.random(in: -0.08...0.08), at: s, dur: 0.2)
        }
    }

    /// Outlined tube lettering with a glow that flickers on.
    private func buildNeon(_ g: CALayer) {
        let cx = area.width / 2, cy = u * 0.5
        let bar = CAShapeLayer()
        let bw = area.width * 0.45
        bar.path = CGPath(roundedRect: CGRect(x: -bw / 2, y: -u * 0.006, width: bw, height: u * 0.012), cornerWidth: u * 0.006, cornerHeight: u * 0.006, transform: nil)
        bar.fillColor = nil; bar.strokeColor = accent.cgColor; bar.lineWidth = u * 0.006
        bar.position = CGPoint(x: cx, y: u * 0.2)
        bar.shadowColor = accent.cgColor; bar.shadowOpacity = 1; bar.shadowRadius = u * 0.03; bar.shadowOffset = .zero
        g.addSublayer(bar)
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let col = i % 2 == 0 ? accent : second(.systemCyan)
            let size = fit(words[i], u * 0.24, maxW: area.width * 0.84, weight: .bold)
            let glow = txt(words[i], size, .clear, weight: .bold, outline: col, outlineWidth: 4)
            glow.l.shadowColor = col.cgColor; glow.l.shadowOpacity = 1; glow.l.shadowRadius = u * 0.04; glow.l.shadowOffset = .zero
            place(glow, cx, cy, in: g); window(glow.l, s, e, flicker: true)
            let core = txt(words[i], size, .clear, weight: .bold, outline: NSColor.white.withAlphaComponent(0.95), outlineWidth: 1.2)
            place(core, cx, cy, in: g); window(core.l, s, e, flicker: true)
        }
    }

    /// The line is one long outlined strip that scrolls to keep the sung word centred; sung words fill in.
    private func buildMarquee(_ g: CALayer, _ next: String, karaoke: Bool = false) {
        let size = u * 0.34, gap = size * 0.35
        var xs: [CGFloat] = [], x: CGFloat = 0
        let ts = words.map { txt($0, size, karaoke ? accent : ink) }
        for t in ts { xs.append(x + t.w / 2); x += t.w + gap }
        let row = CALayer()
        row.bounds = CGRect(x: 0, y: 0, width: x, height: size * 1.4)
        row.anchorPoint = CGPoint(x: 0, y: 0.5)
        let cy = u * 0.5
        for i in words.indices {
            let o = txt(words[i], size, .clear, outline: ink.withAlphaComponent(0.55), outlineWidth: 2.5)
            o.l.position = CGPoint(x: xs[i], y: row.bounds.midY); row.addSublayer(o.l)
            let f = ts[i]
            f.l.position = CGPoint(x: xs[i], y: row.bounds.midY); row.addSublayer(f.l)
            appear(f.l, start(i))
        }
        g.addSublayer(row)
        let total = max(d[words.count], 0.5)
        var times: [Double] = [0], vals: [CGFloat] = [area.width / 2 - xs[0]]
        for i in 1..<max(words.count, 1) where i < words.count {
            times.append(min(max(start(i) / total, times.last!), 1)); vals.append(area.width / 2 - xs[i])
        }
        times.append(1); vals.append(vals.last!)
        if karaoke {  // a ball hops from word to word along the strip
            let dia = size * 0.16, base = row.bounds.midY + size * 0.62, hop = size * 0.3
            let ball = CALayer()
            ball.bounds = CGRect(x: 0, y: 0, width: dia, height: dia); ball.cornerRadius = dia / 2
            ball.backgroundColor = NSColor.white.cgColor
            ball.shadowColor = accent.cgColor; ball.shadowOpacity = 1; ball.shadowRadius = dia * 0.6; ball.shadowOffset = .zero
            ball.position = CGPoint(x: xs[xs.count - 1], y: base)
            row.addSublayer(ball)
            if !reduce {
                var bt: [Double] = [], bv: [NSValue] = []
                for i in words.indices {
                    let t0 = min(start(i) / total, 1)
                    let t1 = i + 1 < words.count ? min(start(i + 1) / total, 1) : min(max(t0, d[words.count] / total), 1)
                    let x0 = xs[i], x1 = i + 1 < words.count ? xs[i + 1] : xs[i]
                    for k in 0..<8 {
                        let fr = Double(k) / 8
                        bt.append(t0 + (t1 - t0) * fr)
                        bv.append(NSValue(point: CGPoint(x: x0 + (x1 - x0) * CGFloat(fr), y: base + hop * CGFloat(4 * fr * (1 - fr)))))
                    }
                }
                if let f0 = bt.first, f0 > 0 { bt.insert(0, at: 0); bv.insert(bv[0], at: 0) }
                bt.append(1); bv.append(NSValue(point: CGPoint(x: xs[xs.count - 1], y: base)))
                var m = 0.0
                let a = CAKeyframeAnimation(keyPath: "position")
                a.values = bv; a.keyTimes = bt.map { m = max(m, $0); return NSNumber(value: m) }; a.calculationMode = .linear
                a.duration = total; a.beginTime = born; a.fillMode = .backwards
                ball.add(a, forKey: "hop")
            }
        }
        row.position = CGPoint(x: vals.last!, y: cy)
        if !reduce && words.count > 1 {
            let a = CAKeyframeAnimation(keyPath: "position.x")
            a.values = vals; a.keyTimes = times.map { NSNumber(value: $0) }; a.calculationMode = .linear
            a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: vals.count - 1)
            a.duration = total; a.beginTime = born; a.fillMode = .backwards
            row.add(a, forKey: "scroll")
        }
        if !next.isEmpty {
            let t = txt(next, fit(next, u * 0.12, maxW: area.width * 0.9, weight: .bold), ink.withAlphaComponent(0.25), weight: .bold)
            place(t, area.width / 2, u * 0.14, in: g)
        }
    }

    /// Each word flies in from far away, hangs, then rushes past the camera; rays pulse behind it.
    private func buildTunnel(_ g: CALayer) {
        let cx = area.width / 2, cy = u * 0.5
        let rays = CAShapeLayer()
        let p = CGMutablePath(), r0 = u * 0.18, r1 = u * 1.1
        for k in 0..<40 {
            let ang = CGFloat(k) / 40 * 2 * .pi
            p.move(to: CGPoint(x: cos(ang) * r0, y: sin(ang) * r0)); p.addLine(to: CGPoint(x: cos(ang) * r1, y: sin(ang) * r1))
        }
        rays.path = p; rays.strokeColor = ink.withAlphaComponent(0.18).cgColor; rays.lineWidth = u * 0.004
        rays.position = CGPoint(x: cx, y: cy)
        g.addSublayer(rays)
        if !reduce {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.isAdditive = true; spin.fromValue = 0; spin.toValue = 0.6; spin.duration = 60; spin.beginTime = born; spin.fillMode = .backwards
            rays.add(spin, forKey: "spin")
        }
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i), dur = max(e - s, 0.05)
            if !reduce {
                let pulse = CABasicAnimation(keyPath: "transform.scale"); pulse.fromValue = 0.75; pulse.toValue = 1.0; pulse.duration = 0.5
                pulse.timingFunction = CAMediaTimingFunction(name: .easeOut); pulse.beginTime = born + s
                rays.add(pulse, forKey: "pulse@\(s)")
            }
            let t = txt(words[i], fit(words[i], u * 0.26, maxW: area.width * 0.8), ink)
            t.l.shadowColor = accent.cgColor; t.l.shadowOpacity = 0.9; t.l.shadowRadius = u * 0.04; t.l.shadowOffset = .zero
            place(t, cx, cy, in: g)
            t.l.opacity = 0
            let a = min(0.28, dur * 0.5) / dur, b = min(0.14, dur * 0.3) / dur
            let times = [0, a, 1 - b, 1].map { NSNumber(value: $0) }
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0.0, 1.0, 1.0, 0.0]; op.keyTimes = times
            var anims: [CAAnimation] = [op]
            if !reduce {
                let sc = CAKeyframeAnimation(keyPath: "transform.scale")
                sc.values = [0.2, 1.0, 1.12, 2.8]; sc.keyTimes = times
                sc.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeIn)]
                anims.append(sc)
            }
            let grp = CAAnimationGroup()
            grp.animations = anims; grp.duration = dur; grp.beginTime = born + s
            t.l.add(grp, forKey: "fly")
        }
    }

    /// One huge letter at a time, filled with the album cover.
    private func buildCutout(_ g: CALayer) {
        let cx = area.width / 2
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let chars = words[i].filter { !$0.isWhitespace }.map { String($0) }
            guard !chars.isEmpty else { continue }
            let small = txt(words[i], fit(words[i], u * 0.06, maxW: area.width * 0.7, weight: .bold), NSColor.white.withAlphaComponent(0.8), weight: .bold)
            place(small, cx, u * 0.1, in: g); window(small.l, s, e)
            let m = chars.count, sp = spoken(i, chars: m) / Double(m)
            for (j, ch) in chars.enumerated() {
                let t = txt(ch, u * 0.78, .white)
                let fill: CALayer
                if let cover {
                    fill = CALayer()
                    fill.contents = cover; fill.contentsGravity = .resizeAspectFill
                    fill.contentsRect = CGRect(x: CGFloat.random(in: 0...0.35), y: CGFloat.random(in: 0...0.35), width: 0.65, height: 0.65)
                } else {
                    let gr = CAGradientLayer()
                    gr.colors = [accent.cgColor, second(.systemPurple).cgColor]
                    fill = gr
                }
                fill.bounds = t.l.bounds
                fill.position = CGPoint(x: cx, y: u * 0.54)
                t.l.position = CGPoint(x: fill.bounds.midX, y: fill.bounds.midY)
                fill.mask = t.l
                g.addSublayer(fill)
                let ls = s + Double(j) * sp
                window(fill, ls, j == m - 1 ? e : ls + sp)
                spring(fill, "transform.scale", from: 0.55, to: 1, at: ls, damping: 11, stiffness: 320)
            }
        }
    }

    static let stopWords: Set<String> = ["the", "and", "you", "are", "for", "that", "with", "this", "was", "but", "not", "all", "its", "got", "get", "she", "him", "her", "his", "your", "they", "them", "than", "then", "when", "what", "who", "how", "can", "had", "has", "have", "out", "yeah", "ooh", "uh"]

    /// A rough rhyme key from the spelling: the last vowel group (spellings that sound alike merged) and what follows it.
    /// Latin letters only; it is a heuristic and will miss rhymes that are spelled differently.
    static func rhymeKey(_ w: String) -> String? {
        let low = w.lowercased().filter { $0.isLetter && $0.isASCII }
        guard low.count >= 3, !LookScene.stopWords.contains(low) else { return nil }
        var t = Array(low)
        if t.last == "e", t.count > 3, !"aeiouy".contains(t[t.count - 2]) { t.removeLast() }  // silent e
        let vowels = Set("aeiouy")
        var j = t.count - 1
        while j >= 0, !vowels.contains(t[j]) { j -= 1 }
        guard j >= 0 else { return nil }
        var i = j
        while i > 0, vowels.contains(t[i - 1]) { i -= 1 }
        var vow = String(t[i...j])
        let same = ["ea": "ee", "ie": "ee", "ei": "ay", "ai": "ay", "ey": "ay", "oa": "ow", "ou": "ow", "ue": "oo", "ew": "oo", "y": "ee"]
        vow = same[vow] ?? vow
        return vow + String(t[(j + 1)...])
    }

    /// Bold flow on a dark page where words that rhyme (with each other or with the last lines) share a colour.
    private func buildRhyme(_ g: CALayer, _ history: [String]) -> CGFloat {
        let cur = words.map { Self.rhymeKey($0) }
        var count: [String: Int] = [:]
        for k in cur { if let k { count[k, default: 0] += 1 } }
        for line in history.suffix(6) { for tok in lyricTokens(line) { if let k = Self.rhymeKey(tok.text) { count[k, default: 0] += 1 } } }
        let cols = palette + Self.popBase
        var assigned: [String: NSColor] = [:]
        var colors: [NSColor] = []
        for k in cur {
            if let k, count[k, default: 0] >= 2 {
                if assigned[k] == nil { assigned[k] = cols[assigned.count % cols.count] }
                colors.append(assigned[k]!)
            } else { colors.append(ink.withAlphaComponent(0.4)) }
        }
        return buildFlow(g, colors: colors, chip: NSColor.white.withAlphaComponent(0.12))
    }

    /// The line sits in a speech bubble on a halftone comic panel; each word pops in as it is sung.
    private func buildComic(_ g: CALayer, _ next: String) {
        let n = words.joined(separator: " ").utf16.count
        let f = flowFit(u * (n <= 14 ? 0.15 : n <= 28 ? 0.115 : 0.09), maxW: area.width * 0.62, maxH: u * 0.5, lineK: 1.1)
        let cx = area.width / 2, cy = u * 0.56
        if mode != .wallpaper {
            let b = CAShapeLayer()
            b.path = CGPath(rect: CGRect(x: u * 0.04, y: u * 0.04, width: area.width - u * 0.08, height: area.height - u * 0.08), transform: nil)
            b.fillColor = nil; b.strokeColor = NSColor.black.cgColor; b.lineWidth = u * 0.014
            g.addSublayer(b)
        }
        let padX = f.size * 0.6, padY = f.size * 0.45
        let bw = (f.rowW.max() ?? 0) + padX * 2, bh = f.block + padY * 2
        let path = CGMutablePath()
        let rad = min(bh * 0.4, 60)
        path.addRoundedRect(in: CGRect(x: -bw / 2, y: -bh / 2, width: bw, height: bh), cornerWidth: rad, cornerHeight: rad)
        let tx = -bw * 0.22, tw = bw * 0.06, tail = u * 0.14
        path.move(to: CGPoint(x: tx - tw, y: -bh / 2 + 3)); path.addLine(to: CGPoint(x: tx + tw, y: -bh / 2 + 3))
        path.addLine(to: CGPoint(x: tx - bw * 0.08, y: -bh / 2 - tail)); path.closeSubpath()
        let bub = CALayer()
        bub.position = CGPoint(x: cx, y: cy)
        func shape(_ fill: NSColor, stroke: NSColor?, width: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) -> CAShapeLayer {
            let l = CAShapeLayer()
            l.path = path; l.fillColor = fill.cgColor; l.strokeColor = stroke?.cgColor; l.lineWidth = width; l.lineJoin = .round
            l.position = CGPoint(x: dx, y: dy)
            return l
        }
        bub.addSublayer(shape(.black, stroke: .black, width: u * 0.026, dx: u * 0.014, dy: -u * 0.014))  // hard drop shadow
        bub.addSublayer(shape(.black, stroke: .black, width: u * 0.026))  // outline
        bub.addSublayer(shape(.white, stroke: nil, width: 0))
        g.addSublayer(bub)
        spring(bub, "transform.scale", from: 0.6, to: 1, at: 0, damping: 10, stiffness: 220)
        let spots = flowSpots(f, centerX: cx, centerY: cy)
        for i in words.indices {
            let t = txt(words[i], f.size, NSColor(white: 0.06, alpha: 1))
            place(t, spots[i].x, spots[i].y, in: g); appear(t.l, start(i))
            spring(t.l, "transform.scale", from: 1.35, to: 1, at: start(i), damping: 10, stiffness: 300)
            if !done(i) {
                let hot = txt(words[i], f.size, accent.blended(withFraction: 0.25, of: .red) ?? accent)
                place(hot, spots[i].x, spots[i].y, in: g); window(hot.l, start(i), end(i))
            }
        }
        if !next.isEmpty {  // the next line as a caption box
            let size = fit(next, u * 0.05, maxW: area.width * 0.7, weight: .bold)
            let t = txt(next, size, NSColor(white: 0.06, alpha: 1), weight: .bold)
            let box = CALayer()
            box.backgroundColor = NSColor(srgbRed: 1, green: 0.97, blue: 0.7, alpha: 1).cgColor
            box.borderColor = NSColor.black.cgColor; box.borderWidth = u * 0.008
            box.bounds = CGRect(x: 0, y: 0, width: t.w + size, height: t.h + size * 0.4)
            box.anchorPoint = CGPoint(x: 0, y: 0)
            box.position = CGPoint(x: u * 0.07, y: u * 0.07)
            g.addSublayer(box)
            place(t, box.position.x + box.bounds.width / 2, box.position.y + box.bounds.height / 2, in: g)
        }
    }

    /// Previous lines scroll up as a dim terminal log; the current one is typed out character by character.
    private func buildTerminal(_ g: CALayer, _ history: [String]) {
        let size = u * 0.075, lh = size * 1.5
        let cw = ("M" as NSString).size(withAttributes: [.font: font(size, .medium, false, true)]).width
        let x0 = area.width * 0.06
        let cols = max(12, Int(area.width * 0.88 / cw)), textCols = cols - 2
        var rows: [[(i: Int, col: Int)]] = [[]]
        var col = 0
        for i in words.indices {
            let len = words[i].count
            if col > 0 && col + 1 + len > textCols { rows.append([]); col = 0 }
            if col > 0 { col += 1 }
            rows[rows.count - 1].append((i, col)); col += len
        }
        let hist = Array(history.suffix(3)).map { l -> String in let t = "> " + l; return t.count > cols ? String(t.prefix(cols - 1)) + "…" : t }
        let total = CGFloat(hist.count + rows.count)
        let top = u * 0.5 + total * lh / 2
        func rowY(_ r: Int) -> CGFloat { top - lh * (CGFloat(r) + 0.5) }
        let dim = ink.withAlphaComponent(0.45)
        for (r, line) in hist.enumerated() {
            let t = txt(line, size, dim, weight: .medium, mono: true)
            place(t, x0 + t.w / 2, rowY(r), in: g)
        }
        let r0 = hist.count
        let prompt = txt(">", size, ink.withAlphaComponent(0.85), weight: .medium, mono: true)
        place(prompt, x0 + cw / 2, rowY(r0), in: g)
        var events: [(Double, CGPoint)] = [(0, CGPoint(x: x0 + 2.5 * cw, y: rowY(r0)))]
        for (r, row) in rows.enumerated() {
            let y = rowY(r0 + r)
            for (i, c0) in row {
                let chars = words[i].map { String($0) }
                let m = chars.count, sp = spoken(i, chars: m) / Double(m)
                for (k, ch) in chars.enumerated() {
                    let t = txt(ch, size, ink, weight: .medium, mono: true)
                    place(t, x0 + (2 + CGFloat(c0 + k) + 0.5) * cw, y, in: g)
                    let ts = start(i) + Double(k) * sp
                    appear(t.l, ts)
                    events.append((ts, CGPoint(x: x0 + (2 + CGFloat(c0 + k) + 1.5) * cw, y: y)))
                }
            }
        }
        let blink = CALayer()
        g.addSublayer(blink)
        let cur = CALayer()
        cur.bounds = CGRect(x: 0, y: 0, width: cw * 0.9, height: size * 1.1)
        cur.backgroundColor = ink.withAlphaComponent(0.9).cgColor
        cur.position = events[events.count - 1].1
        blink.addSublayer(cur)
        if !reduce {
            let b = CAKeyframeAnimation(keyPath: "opacity")
            b.values = [1.0, 0.0]; b.calculationMode = .discrete; b.duration = 1.0; b.repeatCount = .infinity
            blink.add(b, forKey: "blink")
            let total = max(d[words.count], 0.5) + 0.5
            var m = 0.0
            let a = CAKeyframeAnimation(keyPath: "position")
            a.values = events.map { NSValue(point: $0.1) }
            a.keyTimes = events.map { m = max(m, min($0.0 / total, 1)); return NSNumber(value: m) }
            a.calculationMode = .discrete; a.duration = total; a.beginTime = born; a.fillMode = .backwards
            cur.add(a, forKey: "type")
        }
    }

    /// A translucent bar for quiet parts: the line in dim text that brightens word by word.
    private func buildSubtitle(_ g: CALayer) {
        let f = flowFit(u * 0.34, maxW: area.width * 0.9, maxH: u * 0.8, weight: .semibold, lineK: 1.15)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: area.height / 2)
        for i in words.indices {
            let base = txt(words[i], f.size, NSColor.white.withAlphaComponent(0.5), weight: .semibold)
            place(base, spots[i].x, spots[i].y, in: g)
            let hi = txt(words[i], f.size, .white, weight: .semibold)
            place(hi, spots[i].x, spots[i].y, in: g); appear(hi.l, start(i))
        }
    }

    /// The sung word is sharp and large; earlier words blur, shrink and fade into the background.
    private func buildDepth(_ g: CALayer) {
        let n = words.joined(separator: " ").utf16.count
        let f = flowFit(u * (n <= 14 ? 0.26 : n <= 28 ? 0.2 : 0.15), maxW: area.width * 0.88, maxH: u * 0.8)
        let spots = flowSpots(f, centerY: area.height / 2)
        let total = max(d[words.count], 0.5) + 2
        let rF = Double(f.size) * 0.08
        func kt(_ a: [Double]) -> [NSNumber] { var m = 0.0; return a.map { m = min(1, max(m, $0)); return NSNumber(value: m) } }
        for i in words.indices {
            let t = txt(words[i], f.size, ink)
            place(t, spots[i].x, spots[i].y, in: g)
            if reduce { appear(t.l, start(i)); continue }
            let tA = start(i) / total
            let tB = (i + 1 < words.count ? start(i + 1) : d[words.count]) / total
            let tB2 = tB + 0.4 / total
            let blur = CIFilter(name: "CIGaussianBlur")!
            blur.name = "blur"; blur.setValue(rF, forKey: kCIInputRadiusKey)
            t.l.filters = [blur]
            t.l.opacity = 0.25; t.l.transform = CATransform3DMakeScale(0.86, 0.86, 1)  // where it ends up
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0.0, 1.0, 1.0, 0.5, 0.25]; op.keyTimes = kt([0, tA, tB, tB2, 1])
            let bl = CAKeyframeAnimation(keyPath: "filters.blur.inputRadius")
            bl.values = [rF, 0, 0, rF * 0.6, rF]; bl.keyTimes = kt([0, tA, tB, tB2, 1])
            let sc = CAKeyframeAnimation(keyPath: "transform.scale")
            sc.values = [0.8, 1.14, 1.0, 1.0, 0.93, 0.86]; sc.keyTimes = kt([0, tA, tA + 0.15 / total, tB, tB2, 1])
            let grp = CAAnimationGroup()
            grp.animations = [op, bl, sc]; grp.duration = total; grp.beginTime = born; grp.fillMode = .backwards
            t.l.add(grp, forKey: "depth")
        }
    }
}

// MARK: - Demo (--demo-looks <look> <backdrop> <outdir>)
// Opens an ordinary window, plays three sample lines with word timing and saves PNG frames, to check a look without a song.

func runLookDemo(_ a: [String]) {
    guard a.count >= 5, let look = Look(rawValue: a[2]), let mode = Backdrop(rawValue: a[3]) else {
        print("usage: --demo-looks <look> <wallpaper|card|takeover> <outdir>"); exit(2)
    }
    let out = URL(fileURLWithPath: a[4])
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let win = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1280, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
    let stage = LyricStage(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
    let back = NSView(frame: stage.frame)
    back.wantsLayer = true
    let g = CAGradientLayer()
    g.colors = [NSColor(srgbRed: 0.16, green: 0.25, blue: 0.45, alpha: 1).cgColor, NSColor(srgbRed: 0.55, green: 0.28, blue: 0.40, alpha: 1).cgColor]
    g.frame = back.bounds
    back.layer = g
    win.contentView = back
    stage.autoresizingMask = [.width, .height]
    back.addSubview(stage)
    win.makeKeyAndOrderFront(nil)
    LyricStage.lookChoice = look.rawValue
    LyricStage.backdrop = mode
    LyricStage.palette = [.systemPink, .systemYellow, .systemTeal]
    let cctx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    for k in 0..<40 {  // a stand-in album cover: coloured blobs
        cctx.setFillColor(NSColor(hue: CGFloat(k) / 40, saturation: 0.8, brightness: 0.95, alpha: 1).cgColor)
        cctx.fillEllipse(in: CGRect(x: CGFloat.random(in: -50...350), y: CGFloat.random(in: -50...350), width: 140, height: 140))
    }
    LyricStage.cover = cctx.makeImage()
    let lines = ["How many opps you really got?", "I'm finna pass on this body, I'm John Stockton", "Ayy, Mustard on the beat, hoe", "Deebo, any rap nigga, he a free throw"]
    func snap(_ name: String) {
        guard let rep = stage.bitmapImageRepForCachingDisplay(in: stage.bounds) else { return }
        stage.cacheDisplay(in: stage.bounds, to: rep)
        // cacheDisplay shows the model layers; draw the presentation tree on top of a flattened copy when animations are running
        let w = rep.pixelsWide, h = rep.pixelsHigh
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        ctx.scaleBy(x: CGFloat(w) / stage.bounds.width, y: CGFloat(h) / stage.bounds.height)
        back.layer?.render(in: ctx)
        if let p = back.layer?.presentation() { ctx.saveGState(); p.render(in: ctx); ctx.restoreGState() }
        if let img = ctx.makeImage() {
            let r = NSBitmapImageRep(cgImage: img)
            try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
    }
    var t = 0.5
    for (n, line) in lines.enumerated() {
        let toks = lyricTokens(line).count
        let next = n + 1 < lines.count ? lines[n + 1] : ""
        DispatchQueue.main.asyncAfter(deadline: .now() + t) {
            stage.show(line, next, (0...toks).map { Double($0) * 0.38 })
        }
        for (k, off) in [0.5, 1.3, 2.4].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + t + off) { snap("\(look.rawValue)-\(mode.rawValue)-l\(n)-\(k)") }
        }
        t += Double(toks) * 0.38 + 1.2
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.5) { exit(0) }
    app.run()
}

/// `--test-rhyme`: words that rhyme must share a key and words that do not must not (the matcher goes by spelling).
func testRhyme() -> Bool {
    let same = [("beat", "street"), ("night", "light"), ("love", "above"), ("body", "party"), ("fire", "desire"), ("rain", "pain")]
    let diff = [("beat", "boat"), ("night", "nine"), ("love", "live"), ("rain", "run")]
    var bad = 0
    for (a, b) in same where LookScene.rhymeKey(a) != LookScene.rhymeKey(b) || LookScene.rhymeKey(a) == nil { bad += 1; print("should rhyme: \(a) \(b) -> \(LookScene.rhymeKey(a) ?? "nil") \(LookScene.rhymeKey(b) ?? "nil")") }
    for (a, b) in diff where LookScene.rhymeKey(a) == LookScene.rhymeKey(b) { bad += 1; print("should differ: \(a) \(b)") }
    print("rhyme check: \(same.count + diff.count) pairs, \(bad) problems")
    return bad == 0
}
