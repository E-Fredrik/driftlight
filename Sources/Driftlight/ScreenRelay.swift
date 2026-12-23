import AppKit
import Metal
import QuartzCore

// MARK: - Lyrics that jump from screen to screen
// With several screens the lyrics take turns: a line sits on one screen, and the next line travels to a neighbour through the edge
// the two screens share in System Settings > Displays. What travels is the look itself, already singing: the new screen builds its
// scene as always, the scene is moved along the way, and the old screen draws an exact copy of it in the same shared coordinates.
// So a word that leaves one screen comes in on the other at the matching height, in its own font, colour and motion.

/// The part of an edge that two screens share.
struct Gate: Equatable {
    let out: CGVector                // from the first screen into the second: one of (1,0) (-1,0) (0,1) (0,-1)
    let line: CGFloat                // the edge's x when crossing sideways, its y when crossing up or down
    let span: ClosedRange<CGFloat>   // where along the edge both screens are

    /// nil when the screens do not touch, or only at a corner: nothing can cross there.
    static func between(_ a: CGRect, _ b: CGRect) -> Gate? {
        let x = max(a.minX, b.minX)...max(max(a.minX, b.minX), min(a.maxX, b.maxX)), y = max(a.minY, b.minY)...max(max(a.minY, b.minY), min(a.maxY, b.maxY))
        let wide = y.upperBound - y.lowerBound >= 80, tall = x.upperBound - x.lowerBound >= 80, near: CGFloat = 2
        if wide, abs(a.maxX - b.minX) <= near { return Gate(out: CGVector(dx: 1, dy: 0), line: a.maxX, span: y) }
        if wide, abs(a.minX - b.maxX) <= near { return Gate(out: CGVector(dx: -1, dy: 0), line: a.minX, span: y) }
        if tall, abs(a.maxY - b.minY) <= near { return Gate(out: CGVector(dx: 0, dy: 1), line: a.maxY, span: x) }
        if tall, abs(a.minY - b.maxY) <= near { return Gate(out: CGVector(dx: 0, dy: -1), line: a.minY, span: x) }
        return nil
    }

    /// Where the straight way from `p` to `q` meets the edge, moved to the nearest place where both screens really are.
    /// `clear`: how far the line reaches to either side along the edge.
    func crossing(_ p: CGPoint, _ q: CGPoint, clear: CGFloat) -> CGPoint {
        let sideways = out.dx != 0
        let (p1, p2, q1, q2) = sideways ? (p.x, p.y, q.x, q.y) : (p.y, p.x, q.y, q.x)
        let t = q1 == p1 ? 0.5 : min(max((line - p1) / (q1 - p1), 0), 1), half = (span.upperBound - span.lowerBound) / 2, margin = min(clear, half)
        let along = min(max(p2 + (q2 - p2) * t, span.lowerBound + margin), span.upperBound - margin)
        return sideways ? CGPoint(x: line, y: along) : CGPoint(x: along, y: line)
    }

    /// The way from `p` on the first screen over `g` on the edge to `q` on the second. Both curves meet the edge head on, so the whole
    /// way is smooth, and each stays inside its own screen: a line never passes through a place where there is no screen.
    func points(_ p: CGPoint, _ g: CGPoint, _ q: CGPoint) -> [CGPoint] {
        let before = (out.dx != 0 ? abs(line - p.x) : abs(line - p.y)) * 0.6, after = (out.dx != 0 ? abs(q.x - line) : abs(q.y - line)) * 0.6
        func curve(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint) -> [CGPoint] {
            (0...24).map { let t = CGFloat($0) / 24, u = 1 - t; return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y) }
        }
        return curve(p, CGPoint(x: g.x - out.dx * before, y: g.y - out.dy * before), g) + curve(g, CGPoint(x: g.x + out.dx * after, y: g.y + out.dy * after), q).dropFirst()
    }
}

/// How a line gets to the next screen, in the manner of its look.
struct Travel {
    enum Style { case glide, whip, hop, tumble, float, swing }
    let gate: Gate, from: CGPoint, to: CGPoint, edge: CGPoint  // the middle of the line, in the coordinates all screens share
    let style: Style, side: CGFloat, strength: CGFloat
    let first: CGFloat, narrow: CGFloat                        // its size at the start, and where it has to fit through the shared edge
    let t0: CFTimeInterval, time: Double, lag: Double          // `lag`: how much later the last word leaves
    private let points: [CGPoint], lengths: [CGFloat], half: CGFloat  // `half`: how much of the way lies before the edge

    init(_ gate: Gate, from: CGPoint, to: CGPoint, box: CGSize, old: CGRect, look: Look, turn: Int, t0: CFTimeInterval, time: Double, lag: Double) {
        let sideways = gate.out.dx != 0, across = sideways ? box.height : box.width, span = gate.span.upperBound - gate.span.lowerBound
        self.gate = gate; self.to = to; self.t0 = t0; self.time = time; self.lag = lag; side = turn % 2 == 0 ? 1 : -1
        style = Self.style(look); strength = LyricStage.calm ? 0.55 : 1
        first = min(0.85, old.width * 0.9 / max(box.width, 1), old.height * 0.9 / max(box.height, 1))
        narrow = min(1, span * 0.92 / max(across, 1))
        let w = box.width * first / 2, h = box.height * first / 2, room = old.insetBy(dx: min(w + 20, old.width / 2 - 1), dy: min(h + 20, old.height / 2 - 1))
        self.from = CGPoint(x: min(max(from.x, room.minX), room.maxX), y: min(max(from.y, room.minY), room.maxY))
        edge = gate.crossing(self.from, to, clear: across * narrow / 2)
        points = gate.points(self.from, edge, to)
        var sum: CGFloat = 0
        lengths = [0] + zip(points, points.dropFirst()).map { sum += hypot($1.x - $0.x, $1.y - $0.y); return sum }
        half = sum > 0 ? lengths[points.count / 2] / sum : 0.5
    }

    static func style(_ l: Look) -> Style {
        switch l {
        case .drop, .bubbles, .comic, .pop, .cadence, .equalizer, .arcade: .hop
        case .ramp, .warp, .cuts, .tunnel, .marquee, .metro, .videoFreeze: .whip
        case .polaroid, .contact, .sticker, .collage, .callcard, .receipt, .papercut, .cutout, .flap: .tumble
        case .tide, .hush, .sakura, .fireflies, .aurora, .ink, .lava, .fog, .nocturne, .glass, .letter: .float
        case .orbit, .arc, .eclipse, .vinyl, .roadsign, .stars, .bulbs, .neonsign: .swing
        default: .glide
        }
    }

    /// Where the middle of the line is at `x` (0 start, 1 there), with its size and tilt.
    func place(_ x: Double) -> (at: CGPoint, scale: CGFloat, angle: CGFloat) {
        let x = min(max(x, 0), 1), left = CGFloat(1 - x)
        let p = CGFloat(style == .whip ? 1 - pow(1 - x, 4) : x * x * (3 - 2 * x)), want = p * (lengths.last ?? 0)
        let i = min(max(lengths.lastIndex { $0 <= want } ?? 0, 0), points.count - 2), part = lengths[i + 1] - lengths[i], f = part > 0 ? (want - lengths[i]) / part : 0
        var at = CGPoint(x: points[i].x + (points[i + 1].x - points[i].x) * f, y: points[i].y + (points[i + 1].y - points[i].y) * f)
        func soft(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t * t * (3 - 2 * t) }
        let scale = p < half ? soft(first, narrow, p / max(half, 0.001)) : soft(narrow, 1, (p - half) / max(1 - half, 0.001))
        let wide = (gate.span.upperBound - gate.span.lowerBound) * strength
        var off: CGFloat = 0, angle: CGFloat = 0
        switch style {
        case .glide, .whip: break
        case .hop: off = abs(sin(x * 3 * .pi)) * wide * 0.09 * left
        case .float: off = sin(x * 2 * .pi) * wide * 0.05 * side; angle = sin(x * 2 * .pi) * 0.05 * side * strength
        case .tumble: angle = sin(x * .pi) * 0.5 * side * strength + sin(x * 3 * .pi) * 0.12 * left * strength
        case .swing: angle = sin(x * 2.5 * .pi) * 0.26 * left * side * strength
        }
        if gate.out.dx != 0 || style == .hop { at.y += off } else { at.x += off }  // a hop always goes up
        return (at, scale, angle)
    }
}

/// Decides which screen has the line, and sends the words over when it changes.
final class ScreenRelay {
    struct Place { let id: CGDirectDisplayID, frame: CGRect, stage: LyricStage }
    struct Turn: Equatable { var home: CGDirectDisplayID; var from: CGDirectDisplayID?; var gate: Gate? }
    private var seat: CGDirectDisplayID?, line = "", stayed = 0, clock = 0, jumps = 0
    private var visited: [CGDirectDisplayID: Int] = [:]

    /// Can the words reach every screen? One that only meets the others at a corner would stay empty, or keep the lyrics for good;
    /// then every screen shows every line instead.
    static func connected(_ frames: [CGRect]) -> Bool {
        var reached: Set<Int> = [0], edge = [0]
        while let i = edge.popLast() { for j in frames.indices where !reached.contains(j) && Gate.between(frames[i], frames[j]) != nil { reached.insert(j); edge.append(j) } }
        return frames.count > 1 && reached.count == frames.count
    }

    /// `seconds`: how long the line stays, when known. `hold`: how many lines a screen keeps. The same line again (a redraw) never moves.
    func turn(_ new: String, screens: [(id: CGDirectDisplayID, frame: CGRect)], hold: Int, seconds: Double?) -> Turn? {
        guard let first = screens.first else { return nil }
        guard let here = screens.first(where: { $0.id == seat }) else {  // the start, or that screen is gone or covered now
            seat = first.id; line = new; stayed = 1; clock += 1; visited[first.id] = clock
            return Turn(home: first.id)
        }
        guard new != line else { return Turn(home: here.id) }
        line = new
        let ways = screens.compactMap { s in s.id == here.id ? nil : Gate.between(here.frame, s.frame).map { (s.id, $0) } }
        guard stayed >= hold, (seconds ?? 9) >= 1, let next = ways.min(by: { visited[$0.0, default: 0] < visited[$1.0, default: 0] }) else { stayed += 1; return Turn(home: here.id) }
        seat = next.0; stayed = 1; clock += 1; visited[next.0] = clock
        return Turn(home: next.0, from: here.id, gate: next.1)
    }

    func show(_ cur: String, _ next: String, _ delays: [Double], _ roman: String, _ trans: String, on places: [Place]) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, fast = LyricStage.tempo == .hype
        guard let turn = turn(cur, screens: places.map { ($0.id, $0.frame) }, hold: fast ? 1 : 2, seconds: delays.last),
              let home = places.first(where: { $0.id == turn.home }) else { return }
        let words = lyricTokens(cur).count, old = places.first { $0.id == turn.from }, seconds = delays.last ?? 3
        let start = old.map { p in p.stage.lineBox().map { CGPoint(x: $0.midX + p.frame.minX, y: $0.midY + p.frame.minY) } ?? CGPoint(x: p.frame.midX, y: p.frame.midY) }  // before the new line replaces it
        let moves = turn.gate != nil && !still && words > 0
        let time = min(fast ? 0.7 : min(max(0.95, seconds * 0.35), LyricStage.calm ? 1.6 : 1.3), seconds * 0.6), lag = min(0.28, Double(words - 1) * 0.06, time * 0.4)
        let framed = LyricStage.backdrop == .card  // the card cuts off what leaves it, so a copy travels on this screen too
        for p in places {
            if p.id == home.id { p.stage.show(cur, next, delays, roman, trans, arrive: moves && framed ? time + lag - 0.1 : 0) }
            else { p.stage.show(cur, next, delays, roman, trans, rest: p.id == old?.id ? turn.gate?.out ?? .zero : .zero) }
        }
        guard moves, let gate = turn.gate, let old, let start, let box = home.stage.lineBox() else { return }
        jumps += 1
        let trip = Travel(gate, from: start, to: CGPoint(x: box.midX + home.frame.minX, y: box.midY + home.frame.minY), box: box.size, old: old.frame,
                          look: home.stage.shownLook, turn: jumps, t0: CACurrentMediaTime(), time: time, lag: lag)
        home.stage.travel(trip, origin: home.frame.origin)
        old.stage.mirror(home.stage, offset: CGPoint(x: home.frame.minX - old.frame.minX, y: home.frame.minY - old.frame.minY), for: time + lag)
        if framed { home.stage.mirror(home.stage, offset: .zero, for: time + lag); home.stage.shownLine?.removeAnimation(forKey: "travel") }
    }
}

extension CALayer {
    /// The same layer once more, with everything in it and every animation at the same moment.
    func twin() -> CALayer {
        let c: CALayer
        switch self {
        case let t as LyricText: let n = LyricText(); n.text = t.text; n.room = t.room; n.mark = t.mark; n.held = t.held; t.echo = n; c = n
        case let l as CAShapeLayer:
            let n = CAShapeLayer(); n.path = l.path; n.fillColor = l.fillColor; n.fillRule = l.fillRule; n.strokeColor = l.strokeColor; n.strokeStart = l.strokeStart; n.strokeEnd = l.strokeEnd
            n.lineWidth = l.lineWidth; n.miterLimit = l.miterLimit; n.lineCap = l.lineCap; n.lineJoin = l.lineJoin; n.lineDashPhase = l.lineDashPhase; n.lineDashPattern = l.lineDashPattern; c = n
        case let l as CAGradientLayer: let n = CAGradientLayer(); n.colors = l.colors; n.locations = l.locations; n.startPoint = l.startPoint; n.endPoint = l.endPoint; n.type = l.type; c = n
        case let l as CAReplicatorLayer:
            let n = CAReplicatorLayer(); n.instanceCount = l.instanceCount; n.instanceDelay = l.instanceDelay; n.instanceTransform = l.instanceTransform; n.instanceColor = l.instanceColor
            n.instanceAlphaOffset = l.instanceAlphaOffset; c = n
        default: c = CALayer()
        }
        for k in ["bounds", "position", "zPosition", "anchorPoint", "transform", "sublayerTransform", "hidden", "doubleSided", "geometryFlipped", "contents", "contentsRect", "contentsCenter", "contentsGravity",
                  "contentsScale", "masksToBounds", "opaque", "backgroundColor", "cornerRadius", "borderWidth", "borderColor", "opacity", "compositingFilter", "filters", "backgroundFilters", "name",
                  "shadowColor", "shadowOpacity", "shadowOffset", "shadowRadius", "shadowPath"] { c.setValue(value(forKey: k), forKey: k) }
        c.maskedCorners = maskedCorners; c.cornerCurve = cornerCurve; c.allowsGroupOpacity = allowsGroupOpacity
        c.mask = mask?.twin()
        sublayers?.forEach { c.addSublayer($0.twin()) }
        for k in animationKeys() ?? [] { if let a = animation(forKey: k) { c.add(a, forKey: k) } }
        if c is LyricText, c.contents == nil { c.setNeedsDisplay() }
        return c
    }
}

extension LyricStage {
    /// Every piece of text of the line on screen, without the small readings under it.
    private func texts(_ group: CALayer) -> [LyricText] {
        var out: [LyricText] = []
        func walk(_ l: CALayer) { for s in l.sublayers ?? [] where s.name != "readings" { if let t = s as? LyricText { out.append(t) }; walk(s) } }
        walk(group)
        return out
    }
    /// What the look draws besides words (a card, a sign, a stroke), leaving out what is inside `words`.
    private func drawings(_ l: CALayer, outside words: [CALayer] = []) -> [CALayer] {
        if l.name == "readings" || l.name == "bleed" || l is LyricText || words.contains(where: { $0 === l }) { return [] }
        let seen = l.contents != nil || (l.backgroundColor?.alpha ?? 0) > 0 || l is CAShapeLayer || l is CAGradientLayer || l.borderWidth > 0
        return (seen ? [l] : []) + (l.sublayers ?? []).flatMap { drawings($0, outside: words) }
    }
    /// The space the line takes in this view, with its card or sign.
    func lineBox() -> CGRect? {
        guard let root = layer, let group = shownLine else { return nil }
        let words = texts(group).reduce(CGRect.null) { $0.union($1.convert($1.bounds.insetBy(dx: $1.room, dy: $1.room), to: root)) }
        let rest = drawings(group).reduce(CGRect.null) { $0.union($1.convert(($1 as? CAShapeLayer)?.path?.boundingBox ?? $1.bounds, to: root)) }
        let all = words.union(rest).intersection(root.bounds)
        return all.isNull || all.isEmpty ? nil : all
    }

    /// The part of the line that belongs to one word each, when every word has its own; else empty and the line moves as one piece.
    func carriers() -> [CALayer] {
        guard let group = shownLine else { return [] }
        let all = texts(group), names = shownWords.map { $0.lowercased() }
        func inside(_ l: CALayer, _ p: CALayer) -> Bool { var x: CALayer? = l; while let y = x { if y === p { return true }; x = y.superlayer }; return false }
        guard names.count > 1 else { return [] }
        var left = all, out: [CALayer] = []
        for n in names {
            guard let i = left.firstIndex(where: { $0.text.string.lowercased() == n }) else { return [] }
            let t = left[i]
            var l: CALayer = t
            while let p = l.superlayer, p !== group, all.allSatisfy({ !inside($0, p) || $0.text.string == t.text.string }) { l = p }
            guard !out.contains(where: { $0 === l }) else { return [] }
            out.append(l); left.removeAll { inside($0, l) }
        }
        // a second copy of a word, or a card the words are written on, would stay behind
        return left.contains { names.contains($0.text.string.lowercased()) } || !drawings(group, outside: out).isEmpty ? [] : out
    }

    /// Sets the line on its way; it ends where the look put it. `origin` is the screen's corner in the shared coordinates.
    func travel(_ trip: Travel, origin: CGPoint) {
        guard let root = layer, let line = shownLine, let parent = line.superlayer else { return }
        let steps = 72, whole = trip.time + trip.lag
        let goal = parent.convert(CGPoint(x: trip.to.x - origin.x, y: trip.to.y - origin.y), from: root), rx = goal.x - line.position.x, ry = goal.y - line.position.y
        func keyed(_ path: String, _ values: [Any], _ time: Double) -> CAKeyframeAnimation {
            let a = CAKeyframeAnimation(keyPath: path); a.values = values; a.duration = time; a.beginTime = trip.t0; a.fillMode = .backwards; a.calculationMode = .linear
            return a
        }
        let moves = (0...steps).map { i -> NSValue in
            let s = trip.place(Double(i) / Double(steps))
            var m = CATransform3DConcat(line.transform, CATransform3DMakeTranslation(-rx, -ry, 0))
            m = CATransform3DConcat(m, CATransform3DMakeScale(s.scale, s.scale, 1)); m = CATransform3DConcat(m, CATransform3DMakeRotation(s.angle, 0, 0, 1))
            return NSValue(caTransform3D: CATransform3DConcat(m, CATransform3DMakeTranslation(rx + s.at.x - trip.to.x, ry + s.at.y - trip.to.y, 0)))
        }
        let words = trip.lag > 0 ? carriers() : []
        let order = words.indices.sorted { a, b in  // the word that lands furthest in leaves first, so nobody overtakes
            func far(_ l: CALayer) -> CGFloat { let p = l.superlayer?.convert(l.position, to: root) ?? .zero; return p.x * trip.gate.out.dx + p.y * trip.gate.out.dy }
            return far(words[a]) > far(words[b])
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (n, i) in order.enumerated() where n > 0 {
            guard let box = words[i].superlayer else { continue }
            let o = box.convert(CGPoint.zero, to: root), a = box.convert(CGPoint(x: 1, y: 0), to: root), b = box.convert(CGPoint(x: 0, y: 1), to: root)
            let m = CGAffineTransform(a: a.x - o.x, b: a.y - o.y, c: b.x - o.x, d: b.y - o.y, tx: 0, ty: 0)
            guard abs(m.a * m.d - m.b * m.c) > 0.0001 else { continue }
            let back = m.inverted(), late = trip.lag * Double(n) / Double(max(order.count - 1, 1))
            let trail = (0...steps).map { k -> NSValue in
                let t = whole * Double(k) / Double(steps), line = trip.place(t / trip.time), own = trip.place((t - late) / trip.time)
                let behind = CGPoint(x: own.at.x - line.at.x, y: own.at.y - line.at.y).applying(CGAffineTransform(rotationAngle: -line.angle).scaledBy(x: 1 / line.scale, y: 1 / line.scale))
                return NSValue(point: behind.applying(back))
            }
            let follow = keyed("position", trail, whole); follow.isAdditive = true
            words[i].add(follow, forKey: "trail")
        }
        line.add(keyed("transform", moves, trip.time), forKey: "travel")
        CATransaction.commit()
    }

    /// Draws the line of another screen here for a while, where that screen would be. `offset` is that screen's corner seen from this one.
    func mirror(_ other: LyricStage, offset: CGPoint, for seconds: Double) {
        guard let root = layer, let there = other.layer, let line = other.shownLine, let parent = line.superlayer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.sublayers?.filter { $0.name == "flight" }.forEach { $0.removeFromSuperlayer() }  // a fast song: the last one gives way
        let sky = CALayer(), copy = line.twin()
        sky.name = "flight"; sky.frame = parent.convert(parent.bounds, to: there).offsetBy(dx: offset.x, dy: offset.y); sky.bounds.origin = parent.bounds.origin; sky.zPosition = 1
        copy.removeAnimation(forKey: "phrase"); copy.removeAnimation(forKey: "arrive")
        let show = CABasicAnimation(keyPath: "opacity"); show.fromValue = 0; show.toValue = copy.opacity; show.duration = 0.14
        copy.add(show, forKey: "phrase")
        sky.addSublayer(copy); root.addSublayer(sky)
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.08) { sky.removeFromSuperlayer() }
    }
}

// MARK: - Check (--test-screens) and film (--film-screens <outdir> [look])

private let arrangements: [(name: String, frames: [CGRect])] = [
    ("side", [CGRect(x: 0, y: 0, width: 1800, height: 1169), CGRect(x: 1800, y: 756, width: 1920, height: 1080)]),  // higher, on the right
    ("above", [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: -204, y: 982, width: 1920, height: 1080)]),
    ("portrait-left", [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: -1080, y: -500, width: 1080, height: 1920)])]

func testScreens() -> Bool {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("screen check failed:", what) } }
    let a = CGRect(x: 0, y: 0, width: 1000, height: 800)
    check(Gate.between(a, CGRect(x: 1000, y: 800, width: 500, height: 500)) == nil && Gate.between(a, CGRect(x: 1200, y: 0, width: 500, height: 500)) == nil && Gate.between(a, a) == nil, "corner, gap and mirror have no gate")
    check(Gate.between(a, CGRect(x: 0, y: -600, width: 800, height: 600))?.out == CGVector(dx: 0, dy: -1), "screen below")
    for (name, f) in arrangements + arrangements.map({ ($0.name + " back", $0.frames.reversed()) }) {
        guard let g = Gate.between(f[0], f[1]) else { check(false, name + " gate"); continue }
        for _ in 0..<400 {  // from anywhere to anywhere: always on a screen, and over the edge once
            func any(_ s: CGRect) -> CGPoint { let r = s.insetBy(dx: 20, dy: 20); return CGPoint(x: .random(in: r.minX...r.maxX), y: .random(in: r.minY...r.maxY)) }  // words never start or land closer to an edge
            let p = any(f[0]), q = any(f[1]), points = g.points(p, g.crossing(p, q, clear: .random(in: 0...900)), q)
            let on = points.map { pt in f[0].insetBy(dx: -0.5, dy: -0.5).contains(pt) ? 0 : f[1].insetBy(dx: -0.5, dy: -0.5).contains(pt) ? 1 : -1 }
            guard !on.contains(-1), on.first == 0, zip(on, on.dropFirst()).filter({ $0 != $1 }).count == 1 else { check(false, "\(name) \(p) to \(q)"); break }
        }
    }
    let three: [(id: CGDirectDisplayID, frame: CGRect)] = [(1, a), (2, a.offsetBy(dx: 1000, dy: 0)), (3, a.offsetBy(dx: 2000, dy: 0))]
    let r = ScreenRelay()
    var homes: [CGDirectDisplayID] = []
    for n in 0..<7 { homes.append(r.turn("line \(n)", screens: three, hold: 1, seconds: 3)!.home) }
    check(homes == [1, 2, 3, 2, 1, 2, 3], "three in a row: next door only, every screen gets a turn, \(homes)")
    check(r.turn("line 6", screens: three, hold: 1, seconds: 3) == .init(home: 3), "a redraw stays")
    check(r.turn("quick", screens: three, hold: 1, seconds: 0.5)?.home == 3, "a very short line stays")
    check(r.turn("gone", screens: Array(three.prefix(2)), hold: 1, seconds: 3) == .init(home: 1), "its screen was unplugged")
    check(r.turn("alone", screens: Array(three.prefix(1)), hold: 1, seconds: 3) == .init(home: 1) && r.turn("x", screens: [], hold: 1, seconds: 3) == nil, "one screen, no screen")
    let slow = ScreenRelay()
    check((0..<5).map { slow.turn("l\($0)", screens: three, hold: 2, seconds: nil)!.home } == [1, 1, 2, 2, 3], "calm songs keep two lines on a screen")
    check(!ScreenRelay.connected([a]) && !ScreenRelay.connected([a, CGRect(x: 1000, y: 800, width: 9, height: 9)]) && ScreenRelay.connected([a, three[1].frame]) && ScreenRelay.connected(three.map(\.frame).reversed()), "connected")
    check(!ScreenRelay.connected([a, CGRect(x: 1000, y: 800, width: 500, height: 500), CGRect(x: 1500, y: 800, width: 500, height: 500)]) && !ScreenRelay.connected([]), "one screen out of reach")
    for (name, f) in arrangements { for look in [Look.drop, .ramp, .polaroid, .tide, .arc, .neon] {  // where a line starts and ends, and that it goes through the edge
        guard let g = Gate.between(f[0], f[1]) else { continue }
        let to = CGPoint(x: f[1].midX + 100, y: f[1].midY - 60)
        let t = Travel(g, from: CGPoint(x: f[0].minX + 90, y: f[0].minY + 90), to: to, box: CGSize(width: 900, height: 300), old: f[0], look: look, turn: 1, t0: 0, time: 1, lag: 0.2)
        let end = t.place(1), start = t.place(0), span = g.span.upperBound - g.span.lowerBound
        check(hypot(end.at.x - to.x, end.at.y - to.y) < 0.5 && abs(end.scale - 1) < 0.001 && abs(end.angle) < 0.001, "\(name) \(look) ends where the look put it")
        check(f[0].contains(CGRect(x: start.at.x - 450 * start.scale, y: start.at.y - 150 * start.scale, width: 900 * start.scale, height: 300 * start.scale)), "\(name) \(look) starts inside the old screen")
        check((g.out.dx != 0 ? 300 : 900) * t.narrow <= span, "\(name) \(look) fits through the edge")
    } }

    // the real stages: every look, one line on each screen in turn
    let wasLook = LyricStage.lookChoice, wasBack = LyricStage.backdrop
    LyricStage.backdrop = .takeover
    var found = 0, looks = 0, styles = Set<String>()
    for look in Look.allCases where !look.usesVideo {
        autoreleasepool {
            LyricStage.lookChoice = look.rawValue
            let f = arrangements[0].frames, places = f.enumerated().map { ScreenRelay.Place(id: CGDirectDisplayID($0.offset + 1), frame: $0.element, stage: LyricStage(frame: CGRect(origin: .zero, size: $0.element.size))) }
            let relay = ScreenRelay(), lines = ["Walking home tonight", "Under all the lights", "Nobody around here", "Hello again"]
            for (n, line) in lines.enumerated() {
                relay.show(line, n + 1 < lines.count ? lines[n + 1] : "", [0, 0.5, 1, 1.5, 3].suffix(lyricTokens(line).count + 1), "", "", on: places)
                let home = n / 2 % 2
                check(!places[home].stage.shownWords.isEmpty && places[1 - home].stage.shownWords.isEmpty, "\(look) line \(n) on one screen only")
                func strings(_ l: CALayer) -> [String] { ((l as? LyricText).map { [$0.text.string] } ?? []) + (l.sublayers ?? []).flatMap(strings) }
                func count(_ l: CALayer) -> Int { 1 + (l.mask.map(count) ?? 0) + (l.sublayers ?? []).reduce(0) { $0 + count($1) } + (l.animationKeys()?.contains("trail") == true ? 1000 : 0) }
                let copy = places[0].stage.layer?.sublayers?.first { $0.name == "flight" }?.sublayers?.first, real = places[1].stage.shownLine
                if n == 2 {  // the screen that lost the song keeps no words of it
                    let old = lines.prefix(3).flatMap { lyricTokens($0).map { $0.text.lowercased() } }
                    func seen(_ l: CALayer) -> [String] { l.opacity == 0 || l.name == "flight" ? [] : ((l as? LyricText).map { [$0.text.string.lowercased()] } ?? []) + (l.sublayers ?? []).flatMap(seen) }
                    let left = places[0].stage.layer.map(seen) ?? []
                    func next(_ l: CALayer) -> Bool { l.opacity > 0 && (l.name == "next" || (l.sublayers ?? []).contains(where: next)) }
                    check(places[0].stage.layer.map(next) == false, "\(look) still announces the next line")
                    check(!left.contains { t in old.contains { t.split(separator: " ").map(String.init).contains($0) } }, "\(look) leaves words behind: \(left.prefix(4))")
                }
                if n == 2 {  // the look itself travels, and both screens draw the same
                    check(copy != nil && real != nil && strings(copy!) == strings(real!) && count(copy!) == count(real!), "\(look) the copy is complete")
                    check(copy?.animation(forKey: "travel") != nil && real?.animation(forKey: "travel") != nil, "\(look) travels")
                    places[1].stage.retime([0, 0.4, 0.9, 1.4, 2.9].suffix(lyricTokens(line).count + 1))
                    check(places[1].stage.shownLine?.animation(forKey: "travel") != nil, "\(look) a clock correction does not stop it")
                    if !places[1].stage.carriers().isEmpty { found += 1; check(look != .polaroid && look != .receipt && look != .roadsign, "\(look) words stay on their card") }
                    styles.insert("\(Travel.style(places[1].stage.shownLook))")
                }
            }
            looks += 1
            check(places[1].stage.lineBox().map { places[1].stage.bounds.contains($0) } == true, "\(look) the line is on the screen")
        }
    }
    LyricStage.lookChoice = wasLook; LyricStage.backdrop = wasBack
    print("screen checks, failures", bad, "- words leave one by one in", found, "of", looks, "looks, ways to travel:", styles.sorted().joined(separator: ", "))
    return bad == 0
}

/// Pictures of a jump at exact moments, all screens in one picture placed as they are arranged. Nothing is shown on the real screens.
func filmScreens(_ a: [String]) -> Bool {
    guard a.count >= 3, let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue() else { return false }
    let out = URL(fileURLWithPath: a[2]), k: CGFloat = 0.4
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    LyricStage.lookChoice = a.count > 3 ? a[3] : "billboard"; LyricStage.palette = [.systemPink, .systemYellow, .systemTeal]
    for (name, frames) in arrangements {
        let places = frames.enumerated().map { ScreenRelay.Place(id: CGDirectDisplayID($0.offset + 1), frame: $0.element, stage: LyricStage(frame: CGRect(origin: .zero, size: $0.element.size))) }
        let views: [(CARenderer, MTLTexture)] = places.compactMap { p in
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(p.frame.width), height: Int(p.frame.height), mipmapped: false)
            td.usage = [.renderTarget, .shaderRead]; td.storageMode = .shared
            guard let t = gpu.makeTexture(descriptor: td), let l = p.stage.layer else { return nil }
            let root = CALayer(); root.frame = l.bounds; root.backgroundColor = NSColor(srgbRed: 0.2, green: 0.3, blue: 0.45, alpha: 1).cgColor; root.addSublayer(l)
            let r = CARenderer(mtlTexture: t, options: nil); r.layer = root; r.bounds = root.bounds
            return (r, t)
        }
        guard views.count == places.count else { return false }
        let relay = ScreenRelay(), all = frames.reduce(CGRect.null) { $0.union($1) }
        for (n, line) in ["Walking home tonight", "Under all the city lights", "Nobody around here", "Are you there", "Hello again"].enumerated() {
            let count = lyricTokens(line).count, born = CACurrentMediaTime()
            relay.show(line, "", (0...count).map { Double($0) * 0.55 }, "", "", on: places)
            func display(_ l: CALayer) { l.displayIfNeeded(); l.sublayers?.forEach(display); l.mask.map(display) }
            views.forEach { $0.0.layer.map(display) }
            CATransaction.flush()
            for ms in n == 2 || n == 4 ? (ProcessInfo.processInfo.environment["HUSS_MS"]?.split(separator: ",").compactMap { Int($0) } ?? [60, 260, 480, 700, 950, 1700]) : [] {
                guard let ctx = CGContext(data: nil, width: Int(all.width * k), height: Int(all.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                for (p, (r, t)) in zip(places, views) {
                    r.beginFrame(atTime: born + Double(ms) / 1000, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame()
                    if let b = q.makeCommandBuffer() { b.commit(); b.waitUntilCompleted() }
                    usleep(30_000)
                    let w = t.width, h = t.height
                    var px = [UInt8](repeating: 0, count: w * h * 4)
                    t.getBytes(&px, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                    guard let img = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage() else { return false }
                    let r = CGRect(x: (p.frame.minX - all.minX) * k, y: (p.frame.minY - all.minY) * k, width: p.frame.width * k, height: p.frame.height * k)
                    ctx.saveGState(); ctx.translateBy(x: 0, y: r.minY + r.maxY); ctx.scaleBy(x: 1, y: -1)  // Metal's first row is the bottom one
                    ctx.draw(img, in: r); ctx.restoreGState()
                }
                if let i = ctx.makeImage() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name)-\(n)-\(String(format: "%04d", ms)).png")) }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(n == 4 ? 0 : 0.9))
        }
    }
    return true
}

/// The same jump on two small real windows that stand in for screens: some faults only show there, not in `filmScreens`.
func demoScreens(_ a: [String]) -> Never {
    let app = NSApplication.shared, out = URL(fileURLWithPath: a[2])
    app.setActivationPolicy(.accessory)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    LyricStage.lookChoice = a.count > 3 ? a[3] : "billboard"; LyricStage.palette = [.systemPink, .systemYellow, .systemTeal]
    let area = NSScreen.screens[0].visibleFrame
    let frames = [CGRect(x: area.minX, y: area.minY, width: 560, height: 360), CGRect(x: area.minX + 560, y: area.minY + 160, width: 560, height: 330)]
    let windows = frames.map { f in
        let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .floating; w.ignoresMouseEvents = true; w.backgroundColor = .darkGray
        w.contentView = LyricStage(frame: CGRect(origin: .zero, size: f.size)); w.orderFrontRegardless()
        return w
    }
    let places = windows.enumerated().map { ScreenRelay.Place(id: CGDirectDisplayID($0.offset + 1), frame: $0.element.frame, stage: $0.element.contentView as! LyricStage) }
    let relay = ScreenRelay(), all = frames[0].union(frames[1]), top = NSScreen.screens[0].frame.maxY
    func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
    for (n, line) in ["Walking home tonight", "Under all the city lights", "Nobody around here", "Are you there", "Hello again"].enumerated() {
        after(0.4 + Double(n) * 1.8) { relay.show(line, "", (0...lyricTokens(line).count).map { Double($0) * 0.55 }, "", "", on: places) }
        for ms in n == 2 || n == 4 ? [350, 1500] : [] {
            after(0.4 + Double(n) * 1.8 + Double(ms) / 1000) {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-R\(Int(all.minX)),\(Int(top - all.maxY)),\(Int(all.width)),\(Int(all.height))", out.appendingPathComponent("real-\(n)-\(ms).png").path]
                try? p.run()
            }
        }
    }
    after(10.5) { exit(0) }
    app.run()
    exit(1)
}
