import AppKit
import Metal
import QuartzCore

// MARK: - Lyrics that jump from screen to screen
// With several screens the lyrics take turns: a line sits on one screen, and the words of the next line leap to a neighbour
// through the edge the two screens share in System Settings > Displays. Every screen draws the same flight in one shared set of
// coordinates and shows its own part of it, so a word that leaves one screen comes in on the other at the matching height.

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
    /// `shift` moves it along the edge, so the words of a line cross beside each other and not all through one point.
    func crossing(_ p: CGPoint, _ q: CGPoint, shift: CGFloat = 0) -> CGPoint {
        let sideways = out.dx != 0
        let (p1, p2, q1, q2) = sideways ? (p.x, p.y, q.x, q.y) : (p.y, p.x, q.y, q.x)
        let t = q1 == p1 ? 0.5 : min(max((line - p1) / (q1 - p1), 0), 1)
        let length = span.upperBound - span.lowerBound, margin = min(90, length / 4), inner = length / 2 - margin
        let along = min(max(p2 + (q2 - p2) * t, span.lowerBound + margin + min(abs(shift), inner)), span.upperBound - margin - min(abs(shift), inner)) + min(max(shift, -inner), inner)
        return sideways ? CGPoint(x: line, y: along) : CGPoint(x: along, y: line)
    }

    /// From `p` on the first screen to `q` on the second. Both curves meet the edge head on, so the whole way is smooth, and each
    /// stays inside its own screen: a flight never passes through a place where there is no screen.
    func path(_ p: CGPoint, _ q: CGPoint, shift: CGFloat = 0) -> CGPath {
        let g = crossing(p, q, shift: shift), before = (out.dx != 0 ? abs(line - p.x) : abs(line - p.y)) * 0.6, after = (out.dx != 0 ? abs(q.x - line) : abs(q.y - line)) * 0.6
        let path = CGMutablePath()
        path.move(to: p)
        path.addQuadCurve(to: g, control: CGPoint(x: g.x - out.dx * before, y: g.y - out.dy * before))
        path.addQuadCurve(to: q, control: CGPoint(x: g.x + out.dx * after, y: g.y + out.dy * after))
        return path
    }
}

/// Where a word stands: its middle, its width and its tilt.
struct Spot: Equatable {
    var center: CGPoint, width: CGFloat, angle: CGFloat = 0

    /// Rows of words in the middle of `area`, for looks whose words cannot be found one by one.
    static func rows(_ widths: [CGFloat], in area: CGRect) -> [Spot] {
        let gap = area.width * 0.015, most = area.width * 0.7, height = area.height * 0.11
        var rows: [[CGFloat]] = [[]]
        for w in widths {
            if let r = rows.last, !r.isEmpty, r.reduce(0, +) + gap * CGFloat(r.count) + w > most { rows.append([]) }
            rows[rows.count - 1].append(w)
        }
        return rows.enumerated().flatMap { n, row -> [Spot] in
            var x = area.midX - (row.reduce(0, +) + gap * CGFloat(row.count - 1)) / 2
            return row.map { w in defer { x += w + gap }; return Spot(center: CGPoint(x: x + w / 2, y: area.midY + (CGFloat(rows.count - 1) / 2 - CGFloat(n)) * height), width: w) }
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

    func show(_ cur: String, _ next: String, _ delays: [Double], _ roman: String, _ trans: String, on places: [Place]) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, fast = LyricStage.tempo == .hype
        guard let turn = turn(cur, screens: places.map { ($0.id, $0.frame) }, hold: fast ? 1 : 2, seconds: delays.last),
              let home = places.first(where: { $0.id == turn.home }) else { return }
        let words = lyricTokens(cur).map(\.text), old = places.first { $0.id == turn.from }
        let leaving = old.map { p in p.stage.spots().map { Self.moved($0, by: p.frame.origin) } } ?? []  // before the new line replaces them
        let flies = turn.gate != nil && !still && !words.isEmpty
        let time = fast ? 0.46 : LyricStage.calm ? 0.7 : 0.58, spread = min(0.36, Double(words.count) * 0.07)
        for p in places {
            if p.id == home.id { p.stage.show(cur, next, delays, roman, trans, arrive: flies ? time * 0.86 + spread * 0.5 : 0) }
            else { p.stage.show(cur, next, delays, roman, trans, rest: p.id == old?.id ? turn.gate?.out ?? .zero : .zero) }
        }
        guard flies, let gate = turn.gate, let old else { return }
        jumps += 1
        var landing = home.stage.spots().map { Self.moved($0, by: home.frame.origin) }
        if landing.count != words.count {
            let size = home.frame.height * 0.08
            landing = Spot.rows(words.map { Flier.width($0, size) }, in: home.frame)
        }
        let inside = home.frame.insetBy(dx: 40, dy: 40)
        for i in landing.indices { landing[i].center = CGPoint(x: min(max(landing[i].center.x, inside.minX), inside.maxX), y: min(max(landing[i].center.y, inside.minY), inside.maxY)) }
        var fliers: [Flier] = []
        let letters = jumps % 2 == 0 && words.reduce(0) { $0 + $1.count } <= 26  // every other jump a short line goes over letter by letter
        for (i, w) in words.enumerated() {
            let start = leaving.isEmpty ? CGPoint(x: old.frame.midX, y: old.frame.midY) : leaving[i % leaving.count].center
            for piece in letters ? Flier.letters(w, landing[i]) : [(w, landing[i])] {
                fliers.append(Flier(text: piece.0, from: old.frame.insetBy(dx: 20, dy: 20).contains(start) ? start : CGPoint(x: old.frame.midX, y: old.frame.midY), to: piece.1))
            }
        }
        // the word that lands furthest in goes first, so nobody overtakes; the others follow in the same formation
        let sideways = gate.out.dx != 0
        func along(_ p: CGPoint) -> CGFloat { sideways ? p.y : p.x }
        let middle = landing.reduce(0) { $0 + along($1.center) } / CGFloat(max(landing.count, 1))
        for i in fliers.indices { fliers[i].shift = (along(fliers[i].to.center) - middle) * 0.6 }
        fliers.sort { $0.to.center.x * gate.out.dx + $0.to.center.y * gate.out.dy > $1.to.center.x * gate.out.dx + $1.to.center.y * gate.out.dy }
        let t0 = CACurrentMediaTime()
        for p in places where p.id == home.id || p.id == old.id { p.stage.fly(fliers, through: gate, origin: p.frame.origin, at: t0, time: time, spread: spread) }
    }

    private static func moved(_ s: Spot, by o: CGPoint) -> Spot { var s = s; s.center.x += o.x; s.center.y += o.y; return s }
}

/// A word or a letter on its way, in the coordinates all screens share.
struct Flier {
    let text: String, from: CGPoint, to: Spot
    var shift: CGFloat = 0  // how far beside the others it crosses the edge

    static func font(_ size: CGFloat) -> NSFont {
        let f = NSFont.systemFont(ofSize: size, weight: .heavy)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
    }
    static func width(_ s: String, _ size: CGFloat) -> CGFloat { (s as NSString).size(withAttributes: [.font: font(size)]).width }

    /// Each letter of a word, on the spot it has inside the word.
    static func letters(_ word: String, _ s: Spot) -> [(String, Spot)] {
        let all = width(word, 100)
        guard word.count > 1, all > 0 else { return [(word, s)] }
        return word.indices.map { i in
            let left = width(String(word[..<i]), 100), right = width(String(word[...i]), 100), dx = ((left + right) / 2 / all - 0.5) * s.width
            return (String(word[i]), Spot(center: CGPoint(x: s.center.x + dx * cos(s.angle), y: s.center.y + dx * sin(s.angle)), width: (right - left) / all * s.width, angle: s.angle))
        }
    }
}

extension LyricStage {
    /// Where the words of the line on screen stand now, in this view; empty when the look draws them some other way.
    func spots() -> [Spot] {
        guard let root = layer, let group = shownLine else { return [] }
        var found: [LyricText] = []
        func walk(_ l: CALayer) { for s in l.sublayers ?? [] where s.name != "readings" { if let t = s as? LyricText { found.append(t) }; walk(s) } }
        walk(group)
        return shownWords.compactMap { w in
            guard let i = found.firstIndex(where: { $0.text.string.caseInsensitiveCompare(w) == .orderedSame }) else { return nil }
            let l = found.remove(at: i), box = l.bounds.insetBy(dx: l.room, dy: l.room)
            let a = l.convert(CGPoint(x: box.minX, y: box.midY), to: root), b = l.convert(CGPoint(x: box.maxX, y: box.midY), to: root)
            // a box can be wider than its word, so find the word inside it
            let word = min(l.text.size().width / max(box.width, 1), 1), style = l.text.length > 0 ? l.text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle : nil
            let mid = style?.alignment == .center ? 0.5 : style?.alignment == .right ? 1 - word / 2 : word / 2
            return Spot(center: CGPoint(x: a.x + (b.x - a.x) * mid, y: a.y + (b.y - a.y) * mid), width: hypot(b.x - a.x, b.y - a.y) * word, angle: atan2(b.y - a.y, b.x - a.x))
        }
    }

    /// Draws this screen's part of a flight. `origin` is the screen's corner in the shared coordinates.
    func fly(_ fliers: [Flier], through gate: Gate, origin: CGPoint, at t0: CFTimeInterval, time: Double, spread: Double) {
        guard let root = layer else { return }
        let sky = CALayer(), colour = Self.palette.first ?? .white, scale = window?.backingScaleFactor ?? 2
        sky.name = "flight"; sky.frame = root.bounds; sky.zPosition = 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.sublayers?.filter { $0.name == "flight" }.forEach { $0.removeFromSuperlayer() }  // a fast song: the last flight gives way
        var shift = CGAffineTransform(translationX: -origin.x, y: -origin.y)
        for (i, f) in fliers.enumerated() {
            let size = min(max(100 * f.to.width / max(Flier.width(f.text, 100), 1), 14), 260)
            let a = NSAttributedString(string: f.text, attributes: [.font: Flier.font(size), .foregroundColor: NSColor.white])
            let s = a.size(), l = LyricText(a, box: CGRect(x: 0, y: 0, width: ceil(s.width) + 2, height: ceil(s.height)), scale: scale)
            l.shadowColor = colour.cgColor; l.shadowOpacity = 0.9; l.shadowRadius = size * 0.14; l.shadowOffset = .zero
            l.opacity = 0  // model state: gone; only the animation shows it
            let way = CAKeyframeAnimation(keyPath: "position"); way.path = gate.path(f.from, f.to.center, shift: f.shift).copy(using: &shift); way.calculationMode = .paced
            let grow = CAKeyframeAnimation(keyPath: "transform.scale"); grow.values = [0.5, 1.12, 1]; grow.keyTimes = [0, 0.6, 1]
            let turn = CABasicAnimation(keyPath: "transform.rotation.z"); turn.fromValue = f.to.angle + (i % 2 == 0 ? 0.22 : -0.22); turn.toValue = f.to.angle
            for x in [way, grow, turn] { x.duration = time; x.fillMode = .both; x.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1) }
            let show = CAKeyframeAnimation(keyPath: "opacity"); show.values = [0, 1, 1, 0]; show.keyTimes = [0, 0.14, NSNumber(value: time / (time + 0.18)), 1]; show.duration = time + 0.18
            let all = CAAnimationGroup(); all.animations = [way, grow, turn, show]; all.duration = time + 0.18
            all.beginTime = t0 + spread * Double(i) / Double(max(fliers.count, 1)); all.fillMode = .backwards
            l.position = CGPoint(x: f.to.center.x - origin.x, y: f.to.center.y - origin.y)
            l.add(all, forKey: "fly")
            sky.addSublayer(l)
        }
        root.addSublayer(sky)
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + time + spread + 0.6) { sky.removeFromSuperlayer() }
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
            let p = any(f[0]), q = any(f[1]), points = sampled(g.path(p, q, shift: .random(in: -900...900)))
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
    let l = Flier.letters("wave", Spot(center: CGPoint(x: 100, y: 50), width: 80))
    check(l.map(\.0).joined() == "wave" && abs(l.reduce(0) { $0 + $1.1.width } - 80) < 0.5 && l[0].1.center.x < l[3].1.center.x, "letters fill their word")

    // the real stages: every look, one line on each screen in turn
    let wasLook = LyricStage.lookChoice, wasBack = LyricStage.backdrop
    LyricStage.backdrop = .takeover
    var found = 0, looks = 0
    for look in Look.allCases where !look.usesVideo {
        autoreleasepool {
            LyricStage.lookChoice = look.rawValue
            let f = arrangements[0].frames, places = f.enumerated().map { ScreenRelay.Place(id: CGDirectDisplayID($0.offset + 1), frame: $0.element, stage: LyricStage(frame: CGRect(origin: .zero, size: $0.element.size))) }
            let relay = ScreenRelay(), lines = ["Walking home tonight", "Under all the lights", "Nobody around here", "Hello again"]
            for (n, line) in lines.enumerated() {
                relay.show(line, n + 1 < lines.count ? lines[n + 1] : "", [0, 0.5, 1, 1.5, 3].suffix(lyricTokens(line).count + 1), "", "", on: places)
                let home = n / 2 % 2
                check(!places[home].stage.shownWords.isEmpty && places[1 - home].stage.shownWords.isEmpty, "\(look) line \(n) on one screen only")
                let sky = places.map { p in p.stage.layer?.sublayers?.first { $0.name == "flight" }?.sublayers?.count ?? 0 }
                if n == 2 {  // the screen that lost the song keeps no words of it
                    let old = lines.prefix(3).flatMap { lyricTokens($0).map { $0.text.lowercased() } }
                    func seen(_ l: CALayer) -> [String] { l.opacity == 0 || l.name == "flight" ? [] : ((l as? LyricText).map { [$0.text.string.lowercased()] } ?? []) + (l.sublayers ?? []).flatMap(seen) }
                    let left = places[0].stage.layer.map(seen) ?? []
                    func next(_ l: CALayer) -> Bool { l.opacity > 0 && (l.name == "next" || (l.sublayers ?? []).contains(where: next)) }
                    check(places[0].stage.layer.map(next) == false, "\(look) still announces the next line")
                    check(!left.contains { t in old.contains { t.split(separator: " ").map(String.init).contains($0) } }, "\(look) leaves words behind: \(left.prefix(4))")
                }
                if n == 2 { check(sky[0] > 0 && sky[0] == sky[1], "\(look) both screens draw the flight \(sky)") }
            }
            looks += 1
            let s = places[1].stage.spots(); if s.count == 2 { found += 1 }
            check(s.allSatisfy { places[1].stage.bounds.insetBy(dx: -200, dy: -200).contains($0.center) }, "\(look) spots on the screen")
        }
    }
    LyricStage.lookChoice = wasLook; LyricStage.backdrop = wasBack
    print("screen checks, failures", bad, "- words found one by one in", found, "of", looks, "looks")
    return bad == 0
}

private func sampled(_ path: CGPath) -> [CGPoint] {
    var out: [CGPoint] = [], at = CGPoint.zero
    path.applyWithBlock { e in
        let p = e.pointee.points
        switch e.pointee.type {
        case .moveToPoint: at = p[0]; out.append(at)
        case .addQuadCurveToPoint:
            for i in 1...20 { let t = CGFloat(i) / 20, u = 1 - t; out.append(CGPoint(x: u * u * at.x + 2 * u * t * p[0].x + t * t * p[1].x, y: u * u * at.y + 2 * u * t * p[0].y + t * t * p[1].y)) }
            at = p[1]
        default: break
        }
    }
    return out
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
            for ms in n == 2 || n == 4 ? (ProcessInfo.processInfo.environment["HUSS_MS"]?.split(separator: ",").compactMap { Int($0) } ?? [80, 200, 320, 440, 600, 1100]) : [] {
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
                if let i = ctx.makeImage() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name)-\(n == 2 ? "words" : "letters")-\(String(format: "%04d", ms)).png")) }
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
