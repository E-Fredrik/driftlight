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
        // close to the edge but far along it, it first swings out: a short way in would be a sharp corner
        func half(_ a: CGPoint, _ sign: CGFloat) -> [CGPoint] {  // from `a` to the edge
            let (deep, far) = out.dx != 0 ? (abs(line - a.x), abs(g.y - a.y)) : (abs(line - a.y), abs(g.x - a.x)), reach = max(deep * 0.4, min(far * 0.8, 560))  // searched for: the gentlest corner
            let c2 = CGPoint(x: g.x + out.dx * sign * reach, y: g.y + out.dy * sign * reach)
            let c1 = out.dx != 0 ? CGPoint(x: c2.x, y: a.y) : CGPoint(x: a.x, y: c2.y)
            return (0...48).map { let t = CGFloat($0) / 48, u = 1 - t, k = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
                return CGPoint(x: k.0 * a.x + k.1 * c1.x + k.2 * c2.x + k.3 * g.x, y: k.0 * a.y + k.1 * c1.y + k.2 * c2.y + k.3 * g.y) }
        }
        return half(p, -1) + half(q, 1).reversed().dropFirst()
    }
}

/// How a line gets to the next screen: every word leaps over by itself, small at first, a little too big on the way, with a tilt of its own.
/// What lies under the words (a ribbon, a highlighter, a card) follows like cloth in the wind.
struct Travel {
    let gate: Gate, old: CGRect, home: CGRect, from: [CGPoint]  // screens, and where the last line's words stood, in the coordinates all screens share
    let letters: Bool, side: CGFloat, strength: CGFloat
    let t0: CFTimeInterval, time: Double, most: Double          // `time`: one word's way. `most`: how much later than the first the last word may leave

    init(_ gate: Gate, old: CGRect, home: CGRect, from: [CGPoint], turn: Int, t0: CFTimeInterval, time: Double, most: Double) {
        self.gate = gate; self.old = old; self.home = home; self.t0 = t0; self.time = time; self.most = most
        let inside = old.insetBy(dx: min(60, old.width / 4), dy: min(60, old.height / 4))
        self.from = (from.isEmpty ? [CGPoint(x: old.midX, y: old.midY)] : from).map { CGPoint(x: min(max($0.x, inside.minX), inside.maxX), y: min(max($0.y, inside.minY), inside.maxY)) }
        letters = turn % 2 == 0; side = turn % 4 < 2 ? 1 : -1; strength = LyricStage.calm ? 0.6 : 1
    }

    /// The way of one word, or of a point of a cloth.
    struct Leg {
        let to: CGPoint, narrow: CGFloat, delay: Double, tilt: CGFloat
        fileprivate let points: [CGPoint], lengths: [CGFloat], half: CGFloat  // `half`: how much of the way lies before the edge
        var from: CGPoint { points[0] }
    }

    /// Which row each word is in, from the order the words are sung in: a new row starts where the next word stands further left again.
    /// Heights would not do, a bent or tilted row has many. `order`: the word a piece holds; nil goes with the nearest word.
    static func rows(_ boxes: [CGRect], order: [Int?]) -> [Int] {
        var out = [Int](repeating: 0, count: boxes.count), row = 0, last: CGRect?
        let sung = boxes.indices.filter { order[$0] != nil }.sorted { order[$0]! < order[$1]! }
        for i in sung {
            if let l = last, boxes[i].midX < l.midX { row += 1 }
            out[i] = row; last = boxes[i]
        }
        for i in boxes.indices where order[i] == nil {
            if let near = sung.min(by: { hypot(boxes[$0].midX - boxes[i].midX, boxes[$0].midY - boxes[i].midY) < hypot(boxes[$1].midX - boxes[i].midX, boxes[$1].midY - boxes[i].midY) }) { out[i] = out[near] }
        }
        return out
    }

    private var sideways: Bool { gate.out.dx != 0 }
    private var span: CGFloat { gate.span.upperBound - gate.span.lowerBound }

    func leg(_ box: CGRect, from start: CGPoint, lane: CGFloat, delay: Double, tilt: CGFloat = 0) -> Leg {
        let to = CGPoint(x: box.midX, y: box.midY), size = sideways ? box.height : box.width, room = min(size / 2, span / 2)
        let along = min(max(lane, gate.span.lowerBound + room), gate.span.upperBound - room), edge = sideways ? CGPoint(x: gate.line, y: along) : CGPoint(x: along, y: gate.line)
        let points = gate.points(start, edge, to)
        var sum: CGFloat = 0, lengths: [CGFloat] = [0]
        for (p, q) in zip(points, points.dropFirst()) { sum += hypot(q.x - p.x, q.y - p.y); lengths.append(sum) }
        return Leg(to: to, narrow: max(0.72, min(1, span * 0.94 / max(size, 1))), delay: delay, tilt: tilt, points: points, lengths: lengths, half: sum > 0 ? lengths[points.count / 2] / sum : 0.5)
    }
    /// Where along the edge something that ends at `to` crosses: fanned out like the line itself, as far as there is room.
    func lane(_ to: CGPoint, of all: CGRect, tallest: CGFloat) -> CGFloat {
        let start = CGPoint(x: from.map(\.x).reduce(0, +) / CGFloat(from.count), y: from.map(\.y).reduce(0, +) / CGFloat(from.count)), middle = CGPoint(x: all.midX, y: all.midY)
        let c = gate.crossing(start, middle, clear: min(span / 2, (sideways ? all.height : all.width) * 0.35)), spread = (sideways ? all.height : all.width) - tallest
        let squeeze = spread > 1 ? min(0.65, max(0, span * 0.94 - tallest) / spread) : 0
        return sideways ? c.y + (to.y - middle.y) * squeeze : c.x + (to.x - middle.x) * squeeze
    }

    /// `boxes`: where the words end up, `row`: which row each belongs to. In every row the word that lands furthest in goes first, so nobody
    /// overtakes, and the row that is sung first leads.
    func legs(_ boxes: [CGRect], row: [Int]) -> [Leg] {
        let all = boxes.reduce(CGRect.null) { $0.union($1) }
        guard !all.isNull else { return [] }
        var rows = Set(row).sorted().map { r in boxes.indices.filter { row[$0] == r } }
        if gate.out.dy < 0 { rows.reverse() }  // downwards the lowest row is in front
        var delay = [Double](repeating: 0, count: boxes.count), begin = 0.0
        for row in rows {
            var wait = begin
            for i in row.sorted(by: { gate.out.dx < 0 ? boxes[$0].midX < boxes[$1].midX : gate.out.dx > 0 ? boxes[$0].midX > boxes[$1].midX : boxes[$0].midX < boxes[$1].midX }) { delay[i] = wait; wait += 0.065 }
            begin += 0.11
        }
        let latest = delay.max() ?? 0, press = latest > most ? most / latest : 1, tallest = boxes.map { sideways ? $0.height : $0.width }.max() ?? 0
        return boxes.indices.map { i in
            let b = boxes[i]
            return leg(b, from: from[i % from.count], lane: lane(CGPoint(x: b.midX, y: b.midY), of: all, tallest: tallest), delay: delay[i] * press, tilt: (i % 2 == 0 ? 0.24 : -0.24) * side * strength)
        }
    }

    static func soft(_ t: Double) -> Double { let t = min(max(t, 0), 1); return t * t * t * (t * (t * 6 - 15) + 10) }  // starts and stops without a jerk
    /// How far along it is `seconds` after the start: off quickly, landing gently.
    private func progress(_ l: Leg, _ seconds: Double) -> Double { let x = min(max((seconds - l.delay) / time, 0), 1); return Self.soft(1 - pow(1 - x, 1.35)) }
    func spot(_ l: Leg, _ seconds: Double) -> CGPoint {
        let want = CGFloat(progress(l, seconds)) * (l.lengths.last ?? 0), i = min(max(l.lengths.lastIndex { $0 <= want } ?? 0, 0), l.points.count - 2)
        let part = l.lengths[i + 1] - l.lengths[i], f = part > 0 ? (want - l.lengths[i]) / part : 0
        return CGPoint(x: l.points[i].x + (l.points[i + 1].x - l.points[i].x) * f, y: l.points[i].y + (l.points[i + 1].y - l.points[i].y) * f)
    }
    /// A word: small, then a little too big, then as it should be; tilted until it lands.
    func place(_ l: Leg, _ seconds: Double) -> (at: CGPoint, scale: CGFloat, angle: CGFloat) {
        let p = progress(l, seconds), big = l.narrow < 1 ? l.narrow : 1.12
        let scale = p < 0.6 ? 0.5 + (big - 0.5) * CGFloat(Self.soft(p / 0.6)) : big + (1 - big) * CGFloat(Self.soft((p - 0.6) / 0.4))
        return (spot(l, seconds), scale, l.tilt * CGFloat(1 - Self.soft(p)))
    }

    // MARK: cloth

    /// The upper edge of a cloth, or rather its middle line, at one moment: points from its left end to its right end. The end in front pulls,
    /// the rest streams behind it, waves run through it, and it lies down from the front to the back.
    struct Cloth { let leg: Leg, box: CGRect, front: CGFloat, drag: Double, wave: CGFloat, count: Int }  // `front`: which end leads, 0 left, 1 right
    /// `heavy`: a card. It bends, a ribbon flutters.
    func cloth(_ box: CGRect, lane: CGFloat, delay: Double, heavy: Bool) -> Cloth {
        let front: CGFloat = gate.out.dx < 0 ? 0 : gate.out.dx > 0 ? 1 : side > 0 ? 1 : 0
        let middle = CGPoint(x: from.map(\.x).reduce(0, +) / CGFloat(from.count), y: from.map(\.y).reduce(0, +) / CGFloat(from.count))
        let wave = (heavy ? min(46, box.height * 0.09) : min(95, max(20, box.width * 0.09))) * (0.5 + strength / 2)
        return Cloth(leg: leg(box, from: middle, lane: lane, delay: delay), box: box, front: front, drag: heavy ? 0.13 : 0.26, wave: wave, count: min(64, max(12, Int(box.width / (heavy ? 20 : 13)))))
    }
    func end(_ c: Cloth) -> Double { c.leg.delay + time + c.drag }
    func line(_ c: Cloth, _ seconds: Double) -> [CGPoint] {
        (0...c.count).map { k in
            let f = CGFloat(k) / CGFloat(c.count), back = Double(abs(f - c.front)), at = seconds - back * c.drag, x = min(max((at - c.leg.delay) / time, 0), 1), p = Self.soft(1 - pow(1 - x, 1.35))
            let m = spot(c.leg, at), wide = 0.45 + 0.55 * CGFloat(p), wind = CGFloat(sin(x * .pi) * sin(x * .pi)) * (0.35 + 0.65 * CGFloat(back))  // the loose end flutters most
            let ripple = CGFloat(sin(back * 7.5 - seconds * 10.5)) * 0.75 + CGFloat(sin(back * 13 - seconds * 16.5 + 1.3)) * 0.25
            let along = (f - 0.5) * c.box.width * wide
            return CGPoint(x: m.x + along, y: m.y + ripple * wind * c.wave)
        }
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

    private var again: (() -> Void)?  // draws what runs over the edge once more, after the clock was corrected
    /// The clock was corrected in the middle of a line.
    func retimed() { again?() }

    func show(_ cur: String, _ next: String, _ delays: [Double], _ roman: String, _ trans: String, on places: [Place]) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, fast = LyricStage.tempo == .hype
        guard let turn = turn(cur, screens: places.map { ($0.id, $0.frame) }, hold: fast ? 1 : 2, seconds: delays.last),
              let home = places.first(where: { $0.id == turn.home }) else { return }
        let words = lyricTokens(cur).count, old = places.first { $0.id == turn.from }, seconds = delays.last ?? 3, before = old ?? home
        let start = old.map { p in p.stage.wordSpots().map { CGPoint(x: $0.x + p.frame.minX, y: $0.y + p.frame.minY) } } ?? []  // before the new line replaces them
        let moves = turn.gate != nil && !still && words > 0
        let time = min(fast ? 0.62 : LyricStage.calm ? 0.95 : 0.78, seconds * 0.5), most = min(0.42, Double(max(words - 1, 0)) * 0.07, seconds * 0.2)
        let framed = LyricStage.backdrop == .card  // the card cuts off what leaves it, so a copy travels on this screen too
        func beside(_ p: Place) -> [(place: Place, gate: Gate)] { places.compactMap { q in q.id == p.id ? nil : Gate.between(p.frame, q.frame).map { (q, $0) } } }
        func offset(_ p: Place, on q: Place) -> CGPoint { CGPoint(x: p.frame.minX - q.frame.minX, y: p.frame.minY - q.frame.minY) }

        // a line that slides away goes on over the edge
        again = nil
        let around = beside(before), exit = still || framed ? nil : before.stage.exitWay(around.first { $0.gate.out.dx != 0 }?.gate.out)
        for (q, _) in around { q.stage.endSpill(exit, by: before.frame.width) }
        if let exit, !before.stage.slides { for (q, _) in around { q.stage.follow(before.stage, offset: offset(before, on: q), way: exit, by: before.frame.width) } }

        let lane = beside(home).first { $0.gate.out.dx != 0 }.map { ($0.gate.span.lowerBound + $0.gate.span.upperBound) / 2 - home.frame.minY }
        for p in places {
            if p.id == home.id { p.stage.show(cur, next, delays, roman, trans, arrive: moves && framed ? time + most + 0.2 : 0, lane: lane, exit: p.id == before.id ? exit : nil) }
            else { p.stage.show(cur, next, delays, roman, trans, rest: p.id == old?.id ? turn.gate?.out ?? .zero : .zero, exit: p.id == before.id ? exit : nil) }
        }
        guard !still else { return }
        if home.stage.slides || home.stage.hits, !framed {  // it runs, or crashes, over the edge: the neighbours show the rest of it
            let around = beside(home).map(\.place), long = home.stage.slides ? max(seconds, 1) + 6 : 1.4
            func spill() { for q in around { q.stage.mirror(home.stage, offset: offset(home, on: q), for: long, name: "spill") } }
            spill(); again = spill
            return
        }
        guard moves, let gate = turn.gate, let old else { return }
        jumps += 1
        let trip = Travel(gate, old: old.frame, home: home.frame, from: start, turn: jumps, t0: CACurrentMediaTime(), time: time, most: most)
        guard let long = home.stage.travel(trip) else { return }
        old.stage.mirror(home.stage, offset: offset(home, on: old), for: long)
        if framed { home.stage.mirror(home.stage, offset: .zero, for: long); home.stage.landNow() }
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
                  "contentsScale", "masksToBounds", "opaque", "backgroundColor", "cornerRadius", "borderWidth", "borderColor", "opacity", "compositingFilter", "filters", "backgroundFilters", "shouldRasterize", "rasterizationScale", "name",
                  "edgeAntialiasingMask", "shadowColor", "shadowOpacity", "shadowOffset", "shadowRadius", "shadowPath"] { c.setValue(value(forKey: k), forKey: k) }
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
    /// The space the line takes in this view, with its card or sign.
    func lineBox() -> CGRect? {
        guard let root = layer, let group = shownLine else { return nil }
        let all = (group.sublayers ?? []).filter { $0.name != "readings" }.reduce(CGRect.null) { $0.union(box($1, in: root)) }.intersection(root.bounds)
        return all.isNull || all.isEmpty ? nil : all
    }

    /// Where the words of the line on screen stand, for the next line to take off from.
    func wordSpots() -> [CGPoint] { shownLine.map { takeApart($0).words.map { CGPoint(x: $0.box.midX, y: $0.box.midY) } } ?? [] }

    struct WordPart { var layers: [CALayer], box: CGRect, order: Int? }
    struct ClothPart { var layers: [CALayer], box: CGRect, word: Int?, print: [CALayer] = [] }  // `word`: it lies under this one only
    private func box(_ l: CALayer, in root: CALayer) -> CGRect {
        var r = CGRect.null
        func walk(_ l: CALayer) {
            if l.name == "bleed" { return }
            if let t = l as? LyricText {
                let ink = t.text.size(), b = t.bounds.insetBy(dx: t.room, dy: t.room), w = min(ink.width, b.width)
                r = r.union(t.convert(CGRect(x: b.midX - w / 2, y: b.midY - ink.height * 0.36, width: w, height: ink.height * 0.72), to: root))  // the letters, not their line height
            } else if let p = (l as? CAShapeLayer)?.path, !p.isEmpty { let w = ((l as? CAShapeLayer)?.lineWidth ?? 0) / 2; r = r.union(l.convert(p.boundingBox.insetBy(dx: -w, dy: -w), to: root))
            } else if draws(l) { r = r.union(l.convert(l.bounds, to: root)) }
            if l.masksToBounds || l.mask != nil { r = r.union(l.convert(l.bounds, to: root)) } else { l.sublayers?.forEach(walk) }  // what is cut off does not count
        }
        walk(l)
        return r
    }
    private func draws(_ l: CALayer) -> Bool { l.contents != nil || (l.backgroundColor?.alpha ?? 0) > 0 || l.borderWidth > 0 || l is CAGradientLayer || ((l as? CAShapeLayer)?.path != nil) }

    /// The line taken apart: its words, each with every copy of itself, and what is drawn under them.
    private func takeApart(_ line: CALayer) -> (words: [WordPart], cloths: [ClothPart], loose: [CALayer]) {
        guard let root = layer else { return ([], [], []) }
        func isWord(_ l: CALayer) -> Bool { (l is LyricText && l.name != "bleed") || l.name == "pixelWord" }
        var groups: [(name: String, box: CGRect)] = [], group: [ObjectIdentifier: Int] = [:]
        func find(_ l: CALayer) {
            if isWord(l) {
                let name = (l as? LyricText)?.text.string.lowercased() ?? "", b = isWord(l) && !(l is LyricText) ? l.convert(l.bounds, to: root) : box(l, in: root)
                if let i = groups.firstIndex(where: { g in let both = g.box.intersection(b); return g.name == name && !name.isEmpty && !both.isNull && both.width * both.height > 0.5 * min(g.box.width * g.box.height, b.width * b.height) }) {
                    group[ObjectIdentifier(l)] = i; groups[i].box = groups[i].box.union(b)
                } else { group[ObjectIdentifier(l)] = groups.count; groups.append((name, b)) }
            } else { l.sublayers?.forEach(find) }
        }
        line.sublayers?.forEach(find)
        func held(_ l: CALayer) -> Set<Int> { isWord(l) ? Set([group[ObjectIdentifier(l)]].compactMap { $0 }) : (l.sublayers ?? []).reduce(into: []) { $0.formUnion(held($1)) } }
        var layers = [[CALayer]](repeating: [], count: groups.count), under: [CALayer] = [], loose: [CALayer] = []
        func sort(_ l: CALayer) {
            for s in l.sublayers ?? [] {
                let words = held(s)
                if words.count == 1, let w = words.first { layers[w].append(s) }
                else if words.isEmpty { if s.name == "bleed" || box(s, in: root).isNull { loose.append(s) } else { under.append(s) } }
                else { if draws(s) { under.append(s) }; sort(s) }
            }
        }
        sort(line)
        var free = Array(shownWords.map { $0.lowercased() }.enumerated())
        var parts = groups.indices.map { WordPart(layers: layers[$0], box: groups[$0].box, order: nil) }
        for i in groups.indices.sorted(by: { abs(groups[$0].box.midY - groups[$1].box.midY) > 4 ? groups[$0].box.midY > groups[$1].box.midY : groups[$0].box.midX < groups[$1].box.midX }) {  // a word that comes twice: the upper one is sung first
            if let k = free.firstIndex(where: { $0.element == groups[i].name }) { parts[i].order = free.remove(at: k).offset }
        }
        // what lies on or against each other is one cloth
        var cloths: [ClothPart] = []
        for l in under {
            var c = ClothPart(layers: [l], box: draws(l) && !held(l).isEmpty ? l.convert(l.bounds, to: root) : box(l, in: root), word: nil), grown = true
            while grown {
                grown = false
                for (i, o) in cloths.enumerated().reversed() where o.box.insetBy(dx: -3, dy: -3).intersects(c.box) { c.layers = o.layers + c.layers; c.box = c.box.union(o.box); cloths.remove(at: i); grown = true }
            }
            cloths.append(c)
        }
        // a stroke or a highlighter that belongs to one word
        for (w, part) in parts.enumerated() {
            func inner(_ l: CALayer) { for s in l.sublayers ?? [] { if held(s).isEmpty { if s.name != "bleed", draws(s) || s.sublayers?.isEmpty == false, s.mask == nil { let b = box(s, in: root); if !b.isNull, b.width > 8, b.height > 2 { cloths.append(ClothPart(layers: [s], box: b, word: w)) } } } else if !isWord(s) { inner(s) } } }
            part.layers.filter { !isWord($0) }.forEach(inner)
        }
        return (parts, cloths, loose)
    }

    /// The highlighter painted into a word becomes a layer under it, so it can move by itself.
    private func liftMarks(_ line: CALayer) {
        for t in texts(line) {
            guard let colour = t.mark, let parent = t.superlayer else { continue }
            let holder = CALayer(), stroke = CALayer(), b = t.bounds.insetBy(dx: t.room, dy: t.room), r = b.insetBy(dx: -b.height * 0.05, dy: b.height * 0.1)
            holder.bounds = t.bounds; holder.position = t.position; holder.anchorPoint = t.anchorPoint; holder.transform = t.transform; holder.opacity = t.opacity
            stroke.frame = r; stroke.cornerRadius = r.height * 0.2; stroke.backgroundColor = colour
            holder.addSublayer(stroke); parent.insertSublayer(holder, below: t)
            for k in t.animationKeys() ?? [] { if let a = t.animation(forKey: k) { holder.add(a, forKey: k) } }
            t.mark = nil
        }
    }

    /// When the look itself first shows this layer: many highlighters only grow once their word is sung.
    private func appears(_ l: CALayer, in line: CALayer) -> CFTimeInterval {
        var at: CFTimeInterval = 0, x: CALayer? = l
        while let y = x, y !== line {
            for k in y.animationKeys() ?? [] {
                guard let a = y.animation(forKey: k) as? CAPropertyAnimation, ["opacity", "transform.scale", "transform.scale.x", "strokeEnd"].contains(a.keyPath ?? "") else { continue }
                let first = (a as? CABasicAnimation)?.fromValue ?? (a as? CAKeyframeAnimation)?.values?.first
                if let v = first as? NSNumber, v.doubleValue < 0.06 { at = max(at, a.beginTime) }
            }
            x = y.superlayer
        }
        return at
    }

    private func hasWords(_ l: CALayer) -> Bool { l is LyricText || l.name == "pixelWord" || (l.sublayers ?? []).contains(where: hasWords) }
    /// Hides what this layer draws, with `words` not the words inside it.
    private func veil(_ l: CALayer, from t0: CFTimeInterval, for seconds: Double, words: Bool) {
        func hold(_ key: String, _ value: Any) { let a = CABasicAnimation(keyPath: key); a.fromValue = value; a.toValue = value; a.beginTime = t0; a.duration = seconds; a.fillMode = .backwards; l.add(a, forKey: "veil." + key) }
        guard words else {  // in a cover of its own: an animation of the look that starts later would win over one on the layer itself
            guard let parent = l.superlayer, let index = parent.sublayers?.firstIndex(where: { $0 === l }) else { return }
            let cover = CALayer()
            cover.bounds = parent.bounds; cover.position = CGPoint(x: parent.bounds.midX, y: parent.bounds.midY); cover.name = l.name; cover.zPosition = l.zPosition
            parent.insertSublayer(cover, at: UInt32(index)); cover.addSublayer(l)
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 0; a.beginTime = t0; a.duration = seconds; a.fillMode = .backwards; cover.add(a, forKey: "veil.opacity")
            return
        }
        let clear = CGColor(gray: 0, alpha: 0)
        hold("backgroundColor", clear); hold("borderColor", clear); hold("shadowOpacity", 0)
        if l.contents != nil { hold("contents", Self.nothing) }
        if l is CAShapeLayer { hold("fillColor", clear); hold("strokeColor", clear) }
        if let g = l as? CAGradientLayer { hold("colors", (g.colors ?? []).map { _ in clear }) }
    }
    private static let nothing = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!

    /// A picture of some layers of the line as they will be, without the words, cut to `box` (in this view's coordinates).
    private func picture(_ keep: [CALayer], print: [CALayer], of line: CALayer, box: CGRect, scale: CGFloat) -> CGImage? {
        let scale = min(scale, max(0.8, sqrt(1_600_000 / max(1, box.width * box.height))))
        guard let root = layer, let ctx = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale); ctx.translateBy(x: -box.minX, y: -box.minY)
        func isWord(_ l: CALayer) -> Bool { (l is LyricText || l.name == "pixelWord") && !print.contains { p in var x: CALayer? = l; while let y = x { if y === p { return true }; x = y.superlayer }; return false } }
        let apart = print.filter { p in !keep.contains { k in var x: CALayer? = p; while let y = x { if y === k { return true }; x = y.superlayer }; return false } }
        apart.forEach { $0.displayIfNeeded() }; print.forEach { $0.displayIfNeeded() }
        for l in keep + apart {  // each by itself, in its own place: nothing else of the line gets into the picture
            let o = l.convert(CGPoint.zero, to: root), a = l.convert(CGPoint(x: 1, y: 0), to: root), b = l.convert(CGPoint(x: 0, y: 1), to: root)
            var hidden: [CALayer] = []
            func hide(_ x: CALayer) { for s in x.sublayers ?? [] { if isWord(s) { if !s.isHidden { s.isHidden = true; hidden.append(s) } } else { hide(s) } } }
            hide(l)
            var glows: [(CALayer, Float)] = []  // blurring dozens of small glows takes far longer than the whole way
            func dim(_ x: CALayer) { for s in x.sublayers ?? [] { if s.shadowOpacity > 0 { glows.append((s, s.shadowOpacity)); s.shadowOpacity = 0 }; dim(s) } }
            dim(l)
            if keep.count > 6, l.shadowOpacity > 0 { glows.append((l, l.shadowOpacity)); l.shadowOpacity = 0 }
            ctx.saveGState(); ctx.concatenate(CGAffineTransform(a: a.x - o.x, b: a.y - o.y, c: b.x - o.x, d: b.y - o.y, tx: o.x, ty: o.y))
            l.render(in: ctx)
            ctx.restoreGState()
            hidden.forEach { $0.isHidden = false }; glows.forEach { $0.0.shadowOpacity = $0.1 }
        }
        return ctx.makeImage()
    }

    /// Sets the line on its way; every piece ends where the look put it. Returns how long it takes, nil when the line just appears.
    func travel(_ trip: Travel) -> Double? {
        guard let root = layer, let line = shownLine else { return nil }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        liftMarks(line)
        var (words, cloths, loose) = takeApart(line)
        let screen = bounds.width * bounds.height, global = CGAffineTransform(translationX: trip.home.minX, y: trip.home.minY), begin = trip.t0
        if words.count > 60 || (words.isEmpty && cloths.isEmpty) {  // a page as big as the screen: it leans in from that side while it fades in
            let a = CAKeyframeAnimation(keyPath: "position"), n = 40
            a.values = (0...n).map { let t = 1 - CGFloat($0) / CGFloat(n), k = t * t * t * 0.07; return NSValue(point: CGPoint(x: -trip.gate.out.dx * bounds.width * k, y: -trip.gate.out.dy * bounds.height * k)) }
            a.isAdditive = true; a.duration = trip.time * 0.9; a.beginTime = begin; a.fillMode = .backwards
            line.add(a, forKey: "lean")
            return nil
        }
        func keyed(_ path: String, _ values: [Any], _ long: Double) -> CAKeyframeAnimation {
            let a = CAKeyframeAnimation(keyPath: path); a.values = values; a.duration = long; a.beginTime = begin; a.fillMode = .backwards; a.calculationMode = .linear
            return a
        }
        /// Moves layers in a carrier of their own, so the look's own animations are untouched.
        func carry(_ layers: [CALayer], _ leg: Travel.Leg) {
            let long = leg.delay + trip.time, steps = max(30, Int(long * 90)), here = CGPoint(x: leg.to.x - trip.home.minX, y: leg.to.y - trip.home.minY)
            for parent in layers.compactMap(\.superlayer).reduce(into: [CALayer](), { if !$0.contains($1) { $0.append($1) } }) {
                let mine = (parent.sublayers ?? []).filter { l in layers.contains { $0 === l } }
                guard let index = parent.sublayers?.firstIndex(where: { $0 === mine[0] }) else { continue }
                let o = parent.convert(CGPoint.zero, to: root), a = parent.convert(CGPoint(x: 1, y: 0), to: root), b = parent.convert(CGPoint(x: 0, y: 1), to: root)
                let m = CGAffineTransform(a: a.x - o.x, b: a.y - o.y, c: b.x - o.x, d: b.y - o.y, tx: 0, ty: 0)
                guard abs(m.a * m.d - m.b * m.c) > 0.0001 else { continue }
                let carrier = CALayer(), centre = parent.convert(here, from: root)
                carrier.bounds = parent.bounds; carrier.position = CGPoint(x: parent.bounds.midX, y: parent.bounds.midY)
                carrier.name = mine.count == 1 ? mine[0].name : nil; carrier.zPosition = mine[0].zPosition
                parent.insertSublayer(carrier, at: UInt32(index)); mine.forEach { carrier.addSublayer($0) }
                let back = m.inverted(), r = CGPoint(x: centre.x - carrier.position.x, y: centre.y - carrier.position.y)
                carrier.add(keyed("transform", (0...steps).map { k -> NSValue in
                    let s = trip.place(leg, long * Double(k) / Double(steps)), d = CGPoint(x: s.at.x - leg.to.x, y: s.at.y - leg.to.y).applying(back)
                    let t = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-r.x, -r.y, 0), CATransform3DMakeScale(s.scale, s.scale, 1)), CATransform3DMakeRotation(s.angle, 0, 0, 1))
                    return NSValue(caTransform3D: CATransform3DConcat(t, CATransform3DMakeTranslation(r.x + d.x, r.y + d.y, 0)))
                }, long), forKey: "travel")
            }
        }

        func isCard(_ c: ClothPart) -> Bool { c.word == nil && words.filter { c.box.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }.count > 1 && c.box.height > (words.map(\.box.height).max() ?? 0) * 1.3 }
        for i in cloths.indices where isCard(cloths[i]) {  // what is printed on a card and not sung stays on it
            cloths[i].print = words.filter { $0.order == nil && cloths[i].box.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }.flatMap(\.layers)
        }
        let cards = cloths.map(isCard), printed = cloths.flatMap(\.print)
        words.removeAll { w in w.order == nil && w.layers.contains { l in printed.contains { $0 === l } } }

        // the words
        let boxes = words.map { $0.box.applying(global) }, row = Travel.rows(boxes, order: words.map(\.order)), legs = trip.legs(boxes, row: row)
        let all = boxes.reduce(CGRect.null) { $0.union($1) }
        var whole = (legs.map(\.delay).max() ?? 0) + trip.time
        let count = words.reduce(0) { $0 + (($1.layers.first.map { texts($0) + [$0 as? LyricText].compactMap { $0 } }?.first?.text.string.count) ?? 99) }
        var area: CGFloat = 0
        for l in words.flatMap(\.layers) {
            var all = texts(l)
            if let t = l as? LyricText { all.append(t) }
            for t in all { area += t.bounds.width * t.bounds.height * CGFloat(t.text.length) }
        }
        let fine = min(window?.backingScaleFactor ?? 2, sqrt(24_000_000 / max(area, 1)))  // every letter is a picture of its own: together at most about 100 MB, for a second
        let spell = trip.letters && count <= 26 && fine > 0.7 && words.allSatisfy { $0.order != nil && $0.layers.count <= 3 }  // every other time a short line goes over letter by letter
        for (n, word) in words.enumerated() {
            guard spell, let text = word.layers.lazy.compactMap({ ($0 as? LyricText) ?? self.texts($0).first }).first, text.text.string.count > 1 else { carry(word.layers, legs[n]); continue }
            let s = text.text.string, ink = text.text.size().width, b = text.bounds.insetBy(dx: text.room, dy: text.room), left = b.midX - min(ink, b.width) / 2, end = legs[n].delay + trip.time
            func edge(_ k: Int) -> CGFloat { k <= 0 ? -text.room : k >= s.count ? ink + text.room : NSAttributedString(attributedString: text.text.attributedSubstring(from: NSRange(s.startIndex..<s.index(s.startIndex, offsetBy: k), in: s))).size().width }
            /// The word once more with only this letter in ink: its fill, its outline and its glow stay as the look made them.
            func only(_ k: Int, _ l: CALayer) {
                if let t = l as? LyricText, t.text.string.count == s.count {
                    let a = NSMutableAttributedString(attributedString: t.text), mine = NSRange(s.index(s.startIndex, offsetBy: k)..<s.index(s.startIndex, offsetBy: k + 1), in: s)
                    for r in [NSRange(location: 0, length: mine.location), NSRange(location: NSMaxRange(mine), length: a.length - NSMaxRange(mine))] where r.length > 0 { a.addAttributes([.foregroundColor: NSColor.clear, .strokeColor: NSColor.clear], range: r) }
                    t.text = a; t.contentsScale = min(t.contentsScale, fine); t.contents = nil; t.setNeedsDisplay()
                } else if draws(l) { l.isHidden = true; return }
                l.sublayers?.forEach { only(k, $0) }
            }
            for k in 0..<s.count {
                let middle = text.convert(CGPoint(x: left + (max(edge(k), 0) + min(edge(k + 1), ink)) / 2, y: b.midY), to: root), at = CGPoint(x: middle.x + trip.home.minX, y: middle.y + trip.home.minY)
                let from = CGPoint(x: legs[n].from.x + (at.x - boxes[n].midX) * 0.5, y: legs[n].from.y + (at.y - boxes[n].midY) * 0.5), late = min(0.16, 0.026 * Double(s.count - 1)) * Double(trip.gate.out.dx > 0 ? s.count - 1 - k : k) / Double(s.count - 1)
                let leg = trip.leg(CGRect(x: at.x - 1, y: at.y - boxes[n].height / 2, width: 2, height: boxes[n].height), from: from, lane: trip.lane(at, of: all, tallest: boxes[n].height), delay: legs[n].delay + late, tilt: (k % 2 == 0 ? 0.3 : -0.3) * trip.side * trip.strength)
                whole = max(whole, leg.delay + trip.time)
                for l in word.layers {
                    guard let parent = l.superlayer else { continue }
                    let one = CALayer(), copy = l.twin()
                    one.frame = parent.bounds; one.bounds = parent.bounds; one.name = "letter"; one.opacity = 0
                    only(k, copy); one.addSublayer(copy)
                    parent.insertSublayer(one, above: l); carry([one], leg)
                    let show = CABasicAnimation(keyPath: "opacity"); show.fromValue = 1; show.toValue = 1; show.beginTime = begin; show.duration = end + 0.16; show.fillMode = .backwards; one.add(show, forKey: "show")
                }
            }
            word.layers.forEach { veil($0, from: begin, for: end + 0.16, words: false) }
            whole = max(whole, end + 0.16)
        }

        // what lies under them
        let cloth = CALayer(), scale = window?.backingScaleFactor ?? 2  // under everything, in this view's coordinates
        let o = line.convert(CGPoint.zero, from: root), ax = line.convert(CGPoint(x: 1, y: 0), from: root), ay = line.convert(CGPoint(x: 0, y: 1), from: root)
        cloth.anchorPoint = .zero; cloth.position = o; cloth.name = "cloth"
        cloth.transform = CATransform3DMakeAffineTransform(CGAffineTransform(a: ax.x - o.x, b: ax.y - o.y, c: ay.x - o.x, d: ay.y - o.y, tx: 0, ty: 0))
        let order = zip(cloths, cards).sorted { $0.0.box.width * $0.0.box.height > $1.0.box.width * $1.0.box.height }
        cloths = order.map(\.0)
        for (n, c) in cloths.enumerated() {
            let card = c.word == nil && order[n].1
            let near = c.word ?? words.indices.min { hypot(words[$0].box.midX - c.box.midX, words[$0].box.midY - c.box.midY) < hypot(words[$1].box.midX - c.box.midX, words[$1].box.midY - c.box.midY) }
            let after = c.word != nil ? legs[c.word!].delay : near.map { w in words.indices.filter { row[$0] == row[w] }.map { legs[$0].delay }.max() ?? 0 } ?? 0
            let made = trip.cloth(c.box.applying(global), lane: trip.lane(CGPoint(x: c.box.midX + trip.home.minX, y: c.box.midY + trip.home.minY), of: all.isNull ? c.box.applying(global) : all.union(c.box.applying(global)), tallest: trip.gate.out.dx != 0 ? c.box.height : c.box.width),
                                  delay: card ? 0 : after + 0.09, heavy: card), long = trip.end(made)
            if c.word != nil, c.layers.map({ appears($0, in: line) }).max() ?? 0 > begin + long - 0.1 { continue }  // it only grows after the landing
            guard n < 9, c.box.width * c.box.height < screen * 0.6, c.box.width > 3, c.box.height > 1, let image = picture(c.layers, print: c.print, of: line, box: c.box.insetBy(dx: -4, dy: -4), scale: scale) else {
                c.layers.forEach { veil($0, from: begin, for: trip.time * 0.8, words: hasWords($0)) }; c.print.forEach { veil($0, from: begin, for: trip.time * 0.8, words: false) }
                continue
            }
            let b = c.box.insetBy(dx: -4, dy: -4), wide = b.width / CGFloat(made.count), steps = max(40, Int(long * 80))
            let lines = (0...steps).map { trip.line(made, long * Double($0) / Double(steps)).map { CGPoint(x: $0.x - trip.home.minX, y: $0.y - trip.home.minY) } }
            for k in 0..<made.count {  // strips side by side, each slanted so that it meets the next: together they are one waving cloth
                let strip = CALayer()
                strip.bounds = CGRect(x: 0, y: 0, width: wide, height: b.height); strip.anchorPoint = CGPoint(x: 0, y: 0.5); strip.position = .zero; strip.contents = image; strip.opacity = 0
                strip.contentsRect = CGRect(x: CGFloat(k) / CGFloat(made.count), y: 0, width: 1 / CGFloat(made.count), height: 1); strip.edgeAntialiasingMask = [.layerTopEdge, .layerBottomEdge]; strip.contentsGravity = .resize;  // soft sides would show as seams
                strip.contentsScale = scale
                strip.add(keyed("transform", lines.map { p -> NSValue in
                    let l = p[k], r = p[k + 1], thin = min(1, 0.55 + 0.45 * hypot(r.x - l.x, r.y - l.y) / wide)
                    return NSValue(caTransform3D: CATransform3DMakeAffineTransform(CGAffineTransform(a: (r.x - l.x) / wide, b: (r.y - l.y) / wide, c: 0, d: thin, tx: l.x, ty: l.y)))
                }, long), forKey: "travel")
                let show = CAKeyframeAnimation(keyPath: "opacity"); show.values = [0, 1, 1]; show.keyTimes = [0, NSNumber(value: min(0.5, 0.12 / long)), 1]; show.duration = long; show.beginTime = begin; show.fillMode = .backwards
                strip.add(show, forKey: "show")
                cloth.addSublayer(strip)
            }
            c.layers.forEach { veil($0, from: begin, for: long, words: hasWords($0)) }; c.print.forEach { veil($0, from: begin, for: long, words: false) }
            whole = max(whole, long)
        }
        if cloth.sublayers != nil { line.insertSublayer(cloth, at: 0) }
        loose.forEach { veil($0, from: begin, for: trip.time * 0.8, words: false) }
        loose = []
        lighten(line, for: begin + whole - CACurrentMediaTime())
        journey = trip
        scene.film(landed: begin + whole)
        quietUntil = begin + whole  // a beat would bump only one half of it
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, begin + whole - CACurrentMediaTime()) + 0.3) { [weak cloth, weak line] in  // the copies have done their work
            cloth?.removeFromSuperlayer()
            func clean(_ l: CALayer) { for s in l.sublayers ?? [] { if s.sublayers?.first?.name == "letter" { s.removeFromSuperlayer() } else { clean(s) } } }
            line.map(clean)
        }
        return whole
    }

    /// Blurs are what makes a moving scene stutter. A blur that does not change is kept as a picture; one of what lies behind (frosted
    /// glass) would be made anew for every frame on both screens, so it waits until the line stands.
    private func lighten(_ l: CALayer, for seconds: Double) {
        if let glass = l.backgroundFilters, !glass.isEmpty {
            l.backgroundFilters = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds)) { [weak l] in CATransaction.begin(); CATransaction.setDisableActions(true); l?.backgroundFilters = glass; CATransaction.commit() }
        }
        if l.filters?.isEmpty == false, l.animationKeys()?.contains(where: { ((l.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath ?? "").hasPrefix("filters") }) != true {
            l.shouldRasterize = true; l.rasterizationScale = max(1, l.contentsScale)
        }
        l.sublayers?.forEach { lighten($0, for: seconds) }
    }
    /// After the line was built anew in the middle of its way.
    func resume() { if let t = journey, CACurrentMediaTime() < quietUntil { _ = travel(t) } else { journey = nil } }
    func landNow() {
        journey = nil
        func walk(_ l: CALayer) {
            l.removeAnimation(forKey: "travel"); for k in l.animationKeys() ?? [] where k.hasPrefix("veil.") { l.removeAnimation(forKey: k) }
            if l.name == "cloth" || l.sublayers?.first?.name == "letter" { l.removeFromSuperlayer() } else { l.sublayers?.forEach(walk) }
        }
        if let l = shownLine { walk(l) }
    }

    /// Draws the line of another screen here for a while, where that screen would be. `offset` is that screen's corner seen from this one.
    func mirror(_ other: LyricStage, offset: CGPoint, for seconds: Double, name: String = "flight") {
        guard let root = layer, let there = other.layer, let line = other.shownLine, let parent = line.superlayer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.sublayers?.filter { $0.name == name }.forEach { $0.removeFromSuperlayer() }  // a fast song: the last one gives way
        let sky = CALayer(), copy = line.twin()
        sky.name = name; sky.frame = parent.convert(parent.bounds, to: there).offsetBy(dx: offset.x, dy: offset.y); sky.bounds.origin = parent.bounds.origin; sky.zPosition = 1
        copy.removeAnimation(forKey: "phrase"); copy.removeAnimation(forKey: "arrive")
        let show = CABasicAnimation(keyPath: "opacity"); show.fromValue = 0; show.toValue = copy.opacity; show.duration = 0.16
        copy.add(show, forKey: "phrase")
        sky.addSublayer(copy); root.addSublayer(sky)
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.08) { sky.removeFromSuperlayer() }
    }

    /// Where a line of this look goes when it slides away; nil when it does not slide. `near`: the way to a screen at the side.
    func exitWay(_ near: CGVector?) -> CGVector? { slides ? CGVector(dx: -1, dy: 0) : shownLook == .ramp && !hits && !Self.calm ? near : nil }
    static func slideAway(_ l: CALayer, _ way: CGVector, by width: CGFloat) {
        let go = CABasicAnimation(keyPath: "position.x"), dim = CABasicAnimation(keyPath: "opacity"), long = 0.6
        go.isAdditive = true; go.fromValue = 0; go.toValue = way.dx * width * 0.75
        dim.fromValue = l.presentation()?.opacity ?? l.opacity; dim.toValue = 0
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for a in [go, dim] { a.duration = long; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.75, 0.6); l.add(a, forKey: a === go ? "go" : "dim") }
        l.opacity = 0
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + long + 0.02) { l.removeFromSuperlayer() }
    }
    /// What ran over from the neighbour slides on with it, or fades.
    func endSpill(_ way: CGVector?, by width: CGFloat) {
        for s in layer?.sublayers?.filter({ $0.name == "spill" }) ?? [] { s.name = "gone"; Self.slideAway(s, way ?? .zero, by: width) }
    }
    /// The neighbour's line is about to slide this way: its other half.
    func follow(_ other: LyricStage, offset: CGPoint, way: CGVector, by width: CGFloat) {
        mirror(other, offset: offset, for: 0.8, name: "gone")
        if let s = layer?.sublayers?.last(where: { $0.name == "gone" }) { s.sublayers?.first?.removeAnimation(forKey: "phrase"); Self.slideAway(s, way, by: width) }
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
    // the way of every word and cloth: starts and ends where it should, never jerks, stays on the screens and in its order
    for (name, f) in arrangements { for turn in 0..<4 { for big in [false, true] {
        guard let g = Gate.between(f[0], f[1]) else { continue }
        let h: CGFloat = big ? 330 : 90, w = f[1].width * (big ? 0.42 : 0.2), rows = big ? 3 : 2
        let boxes = (0..<rows * 2).map { CGRect(x: f[1].midX - w + CGFloat($0 % 2) * w * 1.02, y: f[1].midY + CGFloat(rows) * h / 2 - CGFloat($0 / 2 + 1) * h, width: w * 0.95, height: h * 0.9) }
        let t = Travel(g, old: f[0], home: f[1], from: [CGPoint(x: f[0].minX + 90, y: f[0].minY + 90), CGPoint(x: f[0].midX, y: f[0].midY)], turn: turn, t0: 0, time: 0.78, most: 0.42)
        let legs = t.legs(boxes, row: boxes.indices.map { $0 / 2 }), label = "\(name) \(turn) \(big ? "big" : "small")", hz = 120.0, last = legs.map(\.delay).max()! + t.time
        func smooth(_ way: [CGPoint], _ what: String) {
            check(f[0].contains(way[0]), label + what + " starts on the old screen")
            check(way.allSatisfy { p in f.contains { $0.insetBy(dx: -60, dy: -60).contains(p) } }, label + what + " leaves the screens")
            let speed = zip(way, way.dropFirst()).map { CGVector(dx: $1.x - $0.x, dy: $1.y - $0.y) }, top = speed.map { hypot($0.dx, $0.dy) }.max()!
            let jerk = zip(speed, speed.dropFirst()).map { hypot($1.dx - $0.dx, $1.dy - $0.dy) }.max()!
            check(jerk < top * 0.2, label + what + " jerks: \(jerk / top)")
        }
        check(last <= t.time + t.most + 0.001, label + " in time")
        for (i, l) in legs.enumerated() {
            let end = t.place(l, last)
            check(hypot(end.at.x - boxes[i].midX, end.at.y - boxes[i].midY) < 0.5 && abs(end.scale - 1) < 0.001 && abs(end.angle) < 0.001, label + " a word ends where the look put it")
            smooth((0...Int(last * hz) + 1).map { t.spot(l, Double($0) / hz) }, " word")
        }
        for heavy in [false, true] {
            let box = heavy ? CGRect(x: f[1].midX - 200, y: f[1].midY - 220, width: 400, height: 440) : CGRect(x: f[1].midX - 420, y: f[1].midY - 60, width: 840, height: 40)
            let c = t.cloth(box, lane: t.lane(CGPoint(x: box.midX, y: box.midY), of: box, tallest: box.height), delay: 0.1, heavy: heavy), long = t.end(c)
            let end = t.line(c, long), flat = zip(end.indices, end).allSatisfy { abs($1.x - (box.minX + box.width * CGFloat($0) / CGFloat(c.count))) < 0.5 && abs($1.y - box.midY) < 0.5 }
            check(flat, label + " a cloth lies down exactly where it belongs")
            let ways = (0...Int(long * hz) + 1).map { t.line(c, Double($0) / hz) }
            for k in [0, c.count / 2, c.count] { smooth(ways.map { $0[k] }, " cloth") }
            let bent = ways.map { p in (p.map(\.y).max()! - p.map(\.y).min()!) }.max()!
            check(bent > (heavy ? 12 : 30), label + " a cloth waves: \(bent)")
            check(ways.allSatisfy { p in zip(p, p.dropFirst()).allSatisfy { hypot($1.x - $0.x, $1.y - $0.y) < box.width / CGFloat(c.count) * 4 + 60 } }, label + " a cloth tears")
        }
    } } }

    let bent = [CGRect(x: 0, y: 200, width: 90, height: 50), CGRect(x: 100, y: 260, width: 90, height: 50), CGRect(x: 200, y: 300, width: 90, height: 50), CGRect(x: 10, y: 130, width: 90, height: 50), CGRect(x: 110, y: 190, width: 90, height: 50), CGRect(x: 0, y: 320, width: 40, height: 6)]
    check(Travel.rows(bent, order: [0, 1, 2, 3, 4, nil]) == [0, 0, 0, 1, 1, 0], "rows of a bent line: \(Travel.rows(bent, order: [0, 1, 2, 3, 4, nil]))")

    // the real stages: every look, one line on each screen in turn
    let wasLook = LyricStage.lookChoice, wasBack = LyricStage.backdrop
    LyricStage.backdrop = .takeover
    var fabric = 0, looks = 0, wasCalm = LyricStage.calm
    for calm in [true, false] { for look in Look.allCases where !look.usesVideo {
        autoreleasepool {
            LyricStage.calm = calm
            LyricStage.lookChoice = look.rawValue
            let f = arrangements[0].frames, places = f.enumerated().map { ScreenRelay.Place(id: CGDirectDisplayID($0.offset + 1), frame: $0.element, stage: LyricStage(frame: CGRect(origin: .zero, size: $0.element.size))) }
            let relay = ScreenRelay(), lines = ["Walking home tonight", "Under all the lights", "Nobody around here", "Hello again"]
            for (n, line) in lines.enumerated() {
                relay.show(line, n + 1 < lines.count ? lines[n + 1] : "", [0, 0.5, 1, 1.5, 3].suffix(lyricTokens(line).count + 1), "", "", on: places)
                let home = n / 2 % 2
                check(!places[home].stage.shownWords.isEmpty && places[1 - home].stage.shownWords.isEmpty, "\(look) line \(n) on one screen only")
                func strings(_ l: CALayer) -> [String] { ((l as? LyricText).map { [$0.text.string] } ?? []) + (l.sublayers ?? []).flatMap(strings) }
                func count(_ l: CALayer) -> Int { 1 + (l.mask.map(count) ?? 0) + (l.sublayers ?? []).reduce(0) { $0 + count($1) } + (l.animationKeys()?.count ?? 0) * 100 }
                let copy = places[0].stage.layer?.sublayers?.first { $0.name == "flight" }?.sublayers?.first, real = places[1].stage.shownLine
                if n == 2 {  // the screen that lost the song keeps no words of it
                    let old = lines.prefix(3).flatMap { lyricTokens($0).map { $0.text.lowercased() } }
                    func seen(_ l: CALayer) -> [String] { l.opacity == 0 || ["flight", "spill", "gone"].contains(l.name) ? [] : ((l as? LyricText).map { [$0.text.string.lowercased()] } ?? []) + (l.sublayers ?? []).flatMap(seen) }
                    let left = places[0].stage.layer.map(seen) ?? []
                    func next(_ l: CALayer) -> Bool { l.opacity > 0 && (l.name == "next" || (l.sublayers ?? []).contains(where: next)) }
                    check(places[0].stage.layer.map(next) == false, "\(look) still announces the next line")
                    check(!left.contains { t in old.contains { t.split(separator: " ").map(String.init).contains($0) } }, "\(look) leaves words behind: \(left.prefix(4))")
                }
                func moving(_ l: CALayer) -> Int { (l.animation(forKey: "travel") != nil ? 1 : 0) + (l.sublayers ?? []).reduce(0) { $0 + moving($1) } }
                if n == 2, places[1].stage.slides {  // a strip runs on over the edge, at a height both screens have
                    let spill = places[0].stage.layer?.sublayers?.first { $0.name == "spill" }?.sublayers?.first, g = Gate.between(f[0], f[1])!
                    check(spill != nil && strings(spill!) == strings(real!), "\(look) runs on over the edge")
                    check(places[1].stage.lineBox().map { g.span.contains($0.midY + f[1].minY) } == true, "\(look) at a height both screens have")
                } else if n == 2, real?.animation(forKey: "lean") == nil {  // the look itself travels, and both screens draw the same
                    check(copy != nil && real != nil && strings(copy!) == strings(real!) && (copy!.sublayers ?? []).map(count) == (real!.sublayers ?? []).map(count), "\(look) the copy is complete")
                    let now = real.map(moving) ?? 0
                    check(now > 0 && copy.map(moving) == now, "\(look) \(calm) travels: \(now), copy \(copy.map(moving) ?? -1)")
                    if real?.sublayers?.first?.name == "cloth" { fabric += 1 } else { check(![.polaroid, .receipt, .roadsign, .sheet].contains(look), "\(look) \(calm) has no cloth") }
                    places[1].stage.retime([0, 0.4, 0.9, 1.4, 2.9].suffix(lyricTokens(line).count + 1))
                    check((places[1].stage.shownLine.map(moving) ?? 0) > 0 || places[1].stage.shownLine?.animation(forKey: "lean") != nil, "\(look) a clock correction does not stop it")
                }
            }
            looks += 1
            check(places[1].stage.lineBox().map { places[1].stage.bounds.contains($0) } == true, "\(look) the line is on the screen")
        }
    } }
    LyricStage.calm = wasCalm
    LyricStage.lookChoice = wasLook; LyricStage.backdrop = wasBack
    print("screen checks, failures", bad, "- something waves in", fabric, "of", looks)
    return bad == 0
}

/// Pictures of a jump at exact moments, all screens in one picture placed as they are arranged. Nothing is shown on the real screens.
func filmScreens(_ a: [String]) -> Bool {
    guard a.count >= 3, let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue() else { return false }
    let out = URL(fileURLWithPath: a[2]), k: CGFloat = 0.4
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    LyricStage.lookChoice = a.count > 3 ? a[3] : "billboard"; LyricStage.palette = [.systemPink, .systemYellow, .systemTeal]
    if ProcessInfo.processInfo.environment["HUSS_LIVELY"] != nil { LyricStage.calm = false }
    if ProcessInfo.processInfo.environment["HUSS_OVER"] != nil { LyricStage.backdrop = .wallpaper }
    let own = ProcessInfo.processInfo.environment["HUSS_LINES"]?.components(separatedBy: "|")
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
        for (n, line) in (own ?? ["Walking home tonight", "Under all the city lights", "Nobody around here", "Are you there", "Hello again"]).enumerated() {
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

/// `--bench-screens [look...]`: how long both screens take to draw one frame while a line crosses, at full resolution. At 120 frames a second there are 8.3 ms.
func benchScreens(_ a: [String]) -> Bool {
    guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue() else { return false }
    LyricStage.palette = [.systemPink, .systemYellow, .systemTeal]; LyricStage.calm = false; LyricStage.backdrop = .wallpaper; LyricStage.powerHits = false
    let picked = a.dropFirst(2).compactMap { Look(rawValue: $0) }, frames = arrangements[0].frames
    var slow: [(Look, Double, Double)] = [], ready: [(Look, Double)] = []
    for look in picked.isEmpty ? Look.allCases.filter({ !$0.usesVideo }) : picked { autoreleasepool {
        LyricStage.lookChoice = look.rawValue
        let places = frames.enumerated().map { ScreenRelay.Place(id: CGDirectDisplayID($0.offset + 1), frame: $0.element, stage: LyricStage(frame: CGRect(origin: .zero, size: $0.element.size))) }
        let views: [(CARenderer, MTLTexture)] = places.compactMap { p in
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(p.frame.width) * 2, height: Int(p.frame.height) * 2, mipmapped: false); td.usage = [.renderTarget, .shaderRead]
            guard let t = gpu.makeTexture(descriptor: td), let l = p.stage.layer else { return nil }
            let root = CALayer(), r = CARenderer(mtlTexture: t, options: [kCARendererMetalCommandQueue: q])
            root.frame = CGRect(x: 0, y: 0, width: l.bounds.width * 2, height: l.bounds.height * 2); l.anchorPoint = .zero; l.position = .zero; l.transform = CATransform3DMakeScale(2, 2, 1); root.addSublayer(l)
            r.layer = root; r.bounds = root.bounds
            return (r, t)
        }
        let relay = ScreenRelay()
        for line in ["Walking home tonight", "Under all the city lights", "Would you stay one more night with me"] {
            let n = lyricTokens(line).count, born = CACurrentMediaTime()
            relay.show(line, "", (0...n).map { Double($0) * 0.4 }, "", "", on: ProcessInfo.processInfo.environment["HUSS_STAY"] != nil ? Array(places.prefix(1)) : places)  // staying: the same line without a crossing
            if line.hasPrefix("Would") { ready.append((look, (CACurrentMediaTime() - born) * 1000)) }
            func display(_ l: CALayer) { l.displayIfNeeded(); l.sublayers?.forEach(display); l.mask.map(display) }
            views.forEach { $0.0.layer.map(display) }; CATransaction.flush()
            guard line.hasPrefix("Would") else { continue }
            var ms: [Double] = []
            for k in 0..<60 {
                let at = born + Double(k) * 0.022, begin = CACurrentMediaTime()
                for (r, _) in views { r.beginFrame(atTime: at, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame() }
                if let b = q.makeCommandBuffer() { b.commit(); b.waitUntilCompleted() }
                if k > 3 { ms.append((CACurrentMediaTime() - begin) * 1000) }  // the first frames also load the pictures of the words
            }
            ms.sort(); slow.append((look, ms[ms.count / 2], ms[ms.count * 95 / 100]))
        }
    } }
    print("slowest to prepare:", ready.sorted { $0.1 > $1.1 }.prefix(12).map { "\($0.0) \(Int($0.1)) ms" }.joined(separator: ", "))
    slow.sort { $0.2 > $1.2 }
    for (l, mid, high) in slow.prefix(12) { print("\(l)".padding(toLength: 14, withPad: " ", startingAt: 0), String(format: "typical %.1f ms, slow frames %.1f ms", mid, high)) }
    print(String(format: "all %d looks: typical %.1f ms, over 8.3 ms: %d", slow.count, slow.map(\.1).sorted()[slow.count / 2], slow.filter { $0.2 > 8.3 }.count))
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
