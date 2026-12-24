import AppKit
import SwiftUI

/// The same "random" hands on every run, so a build never fails by bad luck.
private struct SameEveryTime: RandomNumberGenerator { var s: UInt64 = 7; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return (s >> 33) ^ (s << 29) ^ s } }

/// `--test-pad`: what touches mean, the shapes, the layouts and the settings file. No trackpad needed.
func testPad() -> Bool {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what) }
    func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
    var l = PadLayout(shapes: PadDrawing.starters)
    func play(_ frames: [[CGPoint]], held: Bool = true, _ layout: PadLayout? = nil) -> [PadTouch.Out] { var t = PadTouch(); t.layout = layout ?? l; return frames.flatMap { t.frame($0, held: held) } }

    // sliders
    let up = (0...20).map { [p(0.96, 0.3 + Double($0) * 0.02)] } + [[]]
    let slid = play(up).reduce(0.0) { if case .slide(.right, let d) = $1 { return $0 + d }; return $0 }
    check(abs(slid - 0.4 / 0.85) < 0.03, String(format: "right edge follows the finger (%.2f)", slid))
    check(play((0...20).map { [p(0.04, 0.7 - Double($0) * 0.02)] }).contains { if case .slide(.left, let d) = $0 { return d < 0 }; return false }, "left edge down is less")
    check(!play((0...50).map { [p(0.96, 0.4 + ($0 % 2 == 0 ? 0.004 : -0.004))] }).contains { if case .slide = $0 { return true }; return false }, "a resting finger moves nothing")
    check(play((0...10).map { [p(0.3 + Double($0) * 0.02, 0.05)] }).contains { if case .slide(.bottom, let d) = $0 { return d > 0 }; return false }, "bottom edge goes sideways")
    check(play([[p(0.96, 0.4)], [p(0.5, 0.6)], []]).contains { if case .press = $0 { return true }; return false } == false, "a slider finger that wanders presses no button")
    // key and fingers
    check(play(up, held: false).isEmpty, "nothing happens without the key")
    check(play([[p(0.5, 0.95)], [p(0.5, 0.95), p(0.6, 0.9)], [p(0.5, 0.95)], []]) == [.began(.top), .hover(1), .cancelled], "a second finger gives the touch to macOS until all are up")
    check(play([[p(0.2, 0.4), p(0.7, 0.4)], [p(0.2, 0.6), p(0.7, 0.6)], []]).isEmpty, "two finger scrolling is left alone")
    var t = PadTouch(); t.layout = l
    _ = t.frame([p(0.5, 0.95)], held: true)
    check(t.ownsPointer && t.frame([p(0.5, 0.95)], held: false) == [.cancelled] && !t.ownsPointer, "letting the key go cancels a button")
    check(t.frame([], held: false).isEmpty, "and nothing is pressed when the finger lifts after that")
    // buttons
    check(play([[p(0.1, 0.95)], []]).last == .press(0) && play([[p(0.5, 0.95)], []]).last == .press(1) && play([[p(1.0, 1.0)], []]).last == .press(2) && play([[p(0, 0.85)], []]).last == .press(0), "each button, up to the corners")
    check(play([[p(0.1, 0.95)], [p(0.5, 0.95)], [p(0.9, 0.95)], []]) == [.began(.top), .hover(0), .hover(1), .hover(2), .press(2)], "slide across, the last one runs")
    check(play([[p(0.1, 0.95)], [p(0.1, 0.4)], []]) == [.began(.top), .hover(0), .hover(nil), .cancelled], "pull down and away to change your mind")
    var wide = l; wide.buttons[0].width = 4
    check(PadTouch.button(at: 0.6, in: wide) == 0 && PadTouch.button(at: 0.99, in: wide) == 2, "wide buttons take more room")
    var none = l; none.buttons = []
    check(PadTouch.button(at: 0.5, in: none) == nil && PadTouch.zone(at: p(0.5, 0.95), in: none) == .middle, "no buttons: the top belongs to the middle")
    // middle
    check(play([[p(0.5, 0.5)], [p(0.505, 0.5)], []]) == [.tapped], "a tap in the middle stays a click")
    t = PadTouch(); t.layout = l; _ = t.frame([p(0.5, 0.5)], held: true)
    check(!t.ownsPointer, "and that click is not swallowed")
    let circle = PadDrawing.circle(from: 1, clockwise: true)
    guard case .drawn(let line)? = play(circle.map { [$0] } + [[]]).last else { check(false, "a drawing comes out"); return false }
    check(PadDrawing.match(line, in: l.shapes)?.name == "Circle", "a circle is a circle")
    var off = l; off.top = false; off.left = PadSlider(.off); off.right = PadSlider(.off); off.bottom = PadSlider(.off); off.shapes = []
    check(play([[p(0.5, 0.95)], [p(0.5, 0.4)], []], off).isEmpty, "with every part off the pad does nothing")

    // shapes: 200 shaky hands each
    var rng = SameEveryTime()
    func shaky(_ s: [CGPoint]) -> [CGPoint] {
        let k = Double.random(in: 0.6...1.3, using: &rng), a = Double.random(in: -0.16...0.16, using: &rng), sx = Double.random(in: 0.85...1.15, using: &rng), dx = Double.random(in: -0.08...0.08, using: &rng)
        var wx = 0.0, wy = 0.0
        return s.map { q in
            wx = wx * 0.8 + Double.random(in: -0.006...0.006, using: &rng); wy = wy * 0.8 + Double.random(in: -0.006...0.006, using: &rng)
            let x = (q.x - 0.5) * PadDrawing.aspect * sx, y = q.y - 0.45
            return CGPoint(x: 0.5 + dx + (x * cos(a) - y * sin(a)) * k / PadDrawing.aspect + wx, y: 0.45 + (x * sin(a) + y * cos(a)) * k + wy)
        }
    }
    for (name, s) in [("Circle", circle), ("Tick", PadDrawing.path([(0.33, 0.46), (0.44, 0.24), (0.66, 0.7)])), ("Z", PadDrawing.path([(0.35, 0.7), (0.65, 0.7), (0.35, 0.25), (0.65, 0.25)]))] {
        let r = (0..<200).map { _ in PadDrawing.match(shaky(s), in: l.shapes)?.name }
        let right = r.filter { $0 == name }.count, wrong = r.filter { $0 != nil && $0 != name }.count
        check(right >= 185 && wrong == 0, "\(name): \(right) of 200 shaky ones known, \(wrong) taken for another")
    }
    // a square is close to a sloppy circle, and is taken for one until there is a square of your own
    let square = PadShape(name: "Square", action: PadAction(.copy), samples: [PadDrawing.path([(0.35, 0.7), (0.65, 0.7), (0.65, 0.25), (0.35, 0.25), (0.35, 0.7)])])
    let both = [square] + l.shapes, squares = (0..<200).map { _ in PadDrawing.match(shaky(square.samples[0]), in: both)?.name }, circles = (0..<200).map { _ in PadDrawing.match(shaky(circle), in: both)?.name }
    check(squares.filter { $0 == "Square" }.count > 150 && !squares.contains("Circle") && circles.filter { $0 == "Circle" }.count > 150 && !circles.contains("Square"), "with a square of your own, squares \(squares.filter { $0 == "Square" }.count) and circles \(circles.filter { $0 == "Circle" }.count) of 200, never mixed up")
    func far(_ s: [CGPoint], _ n: String) -> Double { PadDrawing.difference(PadDrawing.even(s)!, to: l.shapes.first { $0.name == n }!) }
    func range(_ c: [(Double, Double)], _ n: String) -> (Double, Double) { let d = (0..<200).map { _ in far(shaky(PadDrawing.path(c)), n) }; return (d.min()!, d.max()!) }
    let ticks = range([(0.33, 0.46), (0.44, 0.24), (0.66, 0.7)], "Tick"), zs = range([(0.35, 0.7), (0.65, 0.7), (0.35, 0.25), (0.65, 0.25)], "Z"), lines = range([(0.2, 0.5), (0.8, 0.5)], "Tick"), ns = range([(0.35, 0.25), (0.35, 0.7), (0.6, 0.25), (0.6, 0.7)], "Z")
    print(String(format: "     differences: tick up to %.2f, Z up to %.2f; a line to the tick from %.2f, an N to the Z from %.2f; limit %.2f", ticks.1, zs.1, lines.0, ns.0, PadDrawing.limit))
    let strangers: [(String, [CGPoint])] = [("a line", PadDrawing.path([(0.2, 0.5), (0.8, 0.5)])), ("a slanted line", PadDrawing.path([(0.35, 0.25), (0.65, 0.7)])), ("an N", PadDrawing.path([(0.35, 0.25), (0.35, 0.7), (0.6, 0.25), (0.6, 0.7)])),
                                            ("a tick drawn backwards", PadDrawing.path([(0.66, 0.7), (0.44, 0.24), (0.33, 0.46)])), ("half a circle", Array(circle.prefix(18))), ("an L", PadDrawing.path([(0.4, 0.75), (0.4, 0.25), (0.65, 0.25)]))]
    for (what, s) in strangers {
        let hits = (0..<200).compactMap { _ in PadDrawing.match(shaky(s), in: l.shapes)?.name }
        check(hits.count <= 4, "\(what) is not taken for one of them (\(hits.count) of 200\(hits.first.map { ", " + $0 } ?? ""))")
    }
    check(PadDrawing.match([], in: l.shapes) == nil && PadDrawing.match([p(0.5, 0.5), p(0.5, 0.5), p(0.5, 0.5)], in: l.shapes) == nil && PadDrawing.match([p(.nan, 0), p(0, 0), p(1, 1)], in: l.shapes) == nil, "empty, still and broken drawings are nothing")
    check(PadDrawing.tooClose([PadDrawing.circle(from: 0.1, clockwise: true)], to: l.shapes)?.name == "Circle" && PadDrawing.tooClose([strangers[2].1], to: l.shapes) == nil, "a new shape too close to an old one is noticed")
    var quiet = l; quiet.shapes[0].on = false
    check(PadDrawing.match(circle, in: quiet.shapes) == nil, "a switched off shape does nothing")

    // steps, keys, templates
    var s = PadSteps(); let n = (0..<100).reduce(0) { a, _ in a + s.add(0.01, step: 0.12) }
    check(n == 8 && s.add(-1, step: 0.12) == -8 || s.add(0, step: 0.12) == 0, "small moves add up to steps")
    check(KeyCombo("cmd+shift+t")?.code == 17 && KeyCombo("cmd+shift+t")?.shown == "⇧⌘T" && KeyCombo("ctrl+`")?.code == 50 && KeyCombo("cmd+nope") == nil && KeyCombo("") == nil && KeyCombo("hyper+a") == nil, "shortcuts are read")
    check(KeyCombo.names.values.allSatisfy { KeyCombo(code: $0, flags: [.maskCommand])?.code == $0 }, "every key survives being recorded")
    check(KeyCombo(code: 122, flags: [.maskSecondaryFn])?.text == "f1" && KeyCombo(code: 123, flags: [.maskSecondaryFn, .maskCommand])?.text == "cmd+left", "F keys and arrows do not carry a stray fn")
    check(PadKind.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "every action has its icon: \(PadKind.allCases.filter { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) == nil }.map(\.rawValue))")
    check(PadSlide.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "every slider has its icon")
    check(PadKind.allCases.allSatisfy { $0.keys == nil || KeyCombo($0.keys!) != nil }, "every built in shortcut is readable")
    check(PadTemplate.all.count == 42 && PadTemplate.all.count == PadTemplate.lines.split(separator: "\n").count && Set(PadTemplate.all.map(\.name)).count == 42, "42 templates, all readable (\(PadTemplate.all.count))")
    check(PadTemplate.all.filter { !$0.apps.isEmpty }.count == 31, "31 of them for apps")
    // which key
    check(PadConfig().keys == [.rightOption] && HoldKey.down([.rightOption], flags: 0x08_0140) && !HoldKey.down([.rightOption], flags: 0x08_0120) && !HoldKey.down([.rightOption], flags: 0x10_0110), "the key to start with is right ⌥, not left ⌥, and right ⌘ is left alone")
    check(HoldKey.down([.rightCommand], flags: 0x10_0110) && !HoldKey.down([.rightCommand], flags: 0x10_0108) && !HoldKey.down([.rightCommand], flags: 0x12_0112) && !HoldKey.down([], flags: 0) && HoldKey.down([.fn, .leftShift], flags: 0x82_0102), "right ⌘ is not left ⌘, and not ⇧⌘")
    // which layout
    var c = PadConfig(); c.layouts.append(PadLayout(app: "com.apple.Safari", name: "Safari", buttons: [PadButton(PadAction(.back))]))
    check(c.layout(for: "com.apple.Safari").name == "Safari" && c.layout(for: "x.y").name == "Everything" && c.layout(for: nil).name == "Everything", "an app's own layout, else the common one")

    // the file
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pad-\(getpid())"), f = dir.appendingPathComponent("pad.json")
    defer { try? FileManager.default.removeItem(at: dir) }
    c.on = true; c.keys = [.fn, .leftOption]; c.hint = .pad; c.knock.on = true; c.knock.sensitivity = 0.8
    try? c.save(f)
    check(PadConfig.load(f) == c, "settings survive the file")
    check((try? FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? Int) == 0o600, "only you can read the file")
    try? Data("{\"on\":true,\"hint\":\"moon\",\"keys\":[\"nope\"],\"layouts\":[{\"app\":\"a\",\"name\":\"A\",\"left\":{\"kind\":\"warp\",\"less\":{\"kind\":\"x\"},\"more\":{\"kind\":\"mute\"}},\"right\":{\"kind\":\"volume\",\"less\":{\"kind\":\"nothing\"},\"more\":{\"kind\":\"nothing\"}},\"bottom\":{\"kind\":\"off\",\"less\":{\"kind\":\"nothing\"},\"more\":{\"kind\":\"nothing\"}},\"buttons\":[],\"shapes\":[],\"top\":true,\"middle\":true}]}".utf8).write(to: f)
    let odd = PadConfig.load(f)
    check(odd.on && odd.hint == .notch && odd.keys == [.rightOption] && odd.layouts.count == 2 && odd.layout(for: "a").left.kind == .off, "names from another version are skipped, the rest is kept")
    try? Data("{broken".utf8).write(to: f)
    let fresh = PadConfig.load(f)
    check(fresh == PadConfig().with(shapesFrom: fresh) && FileManager.default.fileExists(atPath: dir.appendingPathComponent("pad.broken.json").path), "a broken file is put aside, not lost")
    check(PadConfig.load(dir.appendingPathComponent("none.json")).on == false, "off until you switch it on")
    // files from others
    var evil = PadLayout(name: "X", buttons: (0..<30).map { _ in PadButton(PadAction(.script, "rm -rf ~"), width: .infinity) }); evil.left = PadSlider(.own, less: PadAction(.script, "x"), more: PadAction(.item, "/x")); evil.shapes = [PadShape(name: "s", action: PadAction(.script, "x"), samples: [])]
    let safe = evil.safe()
    check(safe.buttons.count == 8 && safe.buttons.allSatisfy { $0.action.kind == .nothing && $0.width == 1 } && safe.left.less.kind == .nothing && safe.left.more.kind == .nothing && safe.shapes[0].action.kind == .nothing, "a layout from somebody else cannot bring commands")
    let sly = PadLayout(name: "Y", buttons: [PadAction(.shortcut, "Wipe"), PadAction(.text, "rm -rf ~\n"), PadAction(.link, "shortcuts://run-shortcut?name=Wipe"), PadAction(.link, "https://a.b"), PadAction(.copy)].map { PadButton($0) }).safe()
    check(sly.buttons.map(\.action.kind) == [.nothing, .nothing, .nothing, .link, .copy], "nor Shortcuts, typed text or links that run something")
    check(!PadAction(.link, "file:///etc/passwd").isReady && !PadAction(.link, "javascript:1").isReady && PadAction(.link, "https://a.b").isReady && !PadAction(.script).isReady && !PadAction(.nothing).isReady, "links are only web links and the like")
    // what the settings page hears while teaching
    MainActor.assumeIsolated {
        let store = PadStore(dir.appendingPathComponent("page.json"))
        store.take("shape|" + circle.map { "\($0.x) \($0.y)" }.joined(separator: " ")); check(store.drawn.count == circle.count, "a drawing reaches the page")
        store.drawn = []; for s in ["shape|1 2", "shape|0.1 0.2 0.3", "shape|a b c d e f", "shape|0.1 0.1 0.1 0.1 9 0.1", "shape", "", "run|rm", "shape|" + String(repeating: "0.1 ", count: 9000)] { store.take(s) }
        check(store.drawn.isEmpty, "anything malformed is dropped")
        let marks = (0..<KnockEar.marks).map { _ in "0.1" }.joined(separator: " ")
        store.take("knock|left 0.2 ? " + marks); check(store.heard?.mode == "left" && store.heard?.marks.count == KnockEar.marks, "a knock reaches the page")
        store.heard = nil; store.take("knock|left nan ? " + marks); store.take("knock|left 0.2 ? 1 2 3"); check(store.heard == nil, "a broken one does not")
        store.config.on = true; store.save(); check(PadConfig.load(dir.appendingPathComponent("page.json")).on, "a change on the page is saved")
    }
    l.buttons = []
    print("control pad, failures", bad)
    return bad == 0
}

private extension PadConfig {
    /// Fresh settings make new ids for their buttons and shapes, which say nothing about the settings.
    func with(shapesFrom o: PadConfig) -> PadConfig {
        var c = self
        for i in c.layouts.indices where o.layouts.indices.contains(i) {
            for k in c.layouts[i].buttons.indices where o.layouts[i].buttons.indices.contains(k) { c.layouts[i].buttons[k].id = o.layouts[i].buttons[k].id }
        }
        return c
    }
}

/// `--test-knock`: made up sensor readings. Real knocks need a real hand, see the Knock page's "Try it".
func testKnock() -> Bool {
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what) }
    let rate = 800.0
    var rng = SameEveryTime()
    /// A stretch of readings with bumps in it. side -1 left, 1 right.
    struct Bump { var t: Double, side: Double, force = 0.25, ring = 90.0, decay = 0.008 }
    func readings(_ seconds: Double, _ bumps: [Bump], noise: Double = 0.002, extra: (Double) -> Double = { _ in 0 }) -> [(Double, [Double], [Double])] {
        (0..<Int(seconds * rate)).map { i in
            let t = Double(i) / rate
            func n(_ k: Double = 1) -> Double { Double.random(in: -1...1, using: &rng) * noise * k }
            var a = [n(), n(), -1 + n() + extra(t)], g = [n(60), n(60), n(20)]
            for b in bumps where t >= b.t && t < b.t + 0.2 {
                let u = t - b.t, w = b.force * exp(-u / b.decay) * cos(u * b.ring * 2 * .pi)
                a[2] -= w; a[0] += w * 0.3 * b.side; a[1] += w * 0.12
                g[1] += w * 60 * b.side; g[0] += w * 25
            }
            return (t, a, g)
        }
    }
    func hear(_ r: [(Double, [Double], [Double])], _ s: Double = 0.5) -> [KnockHeard] { var e = KnockEar(); e.sensitivity = s; return r.compactMap { e.hear($0.1, $0.2, at: $0.0) } }

    check(hear(readings(20, [])).isEmpty, "20 s of a still laptop: no knock")
    check(hear(readings(3, [Bump(t: 1, side: 1), Bump(t: 1.25, side: 1), Bump(t: 1.5, side: 1)])).count == 3, "three quick knocks are three")
    check(hear(readings(3, [Bump(t: 1, side: 1, force: 0.03)])).isEmpty && hear(readings(3, [Bump(t: 1, side: 1, force: 0.03)]), 1).count == 1, "sensitivity decides about soft ones")
    check(hear(readings(6, [], extra: { t in t > 2 && t < 4 ? 0.3 * sin((t - 2) * 2 * .pi) : 0 })).count <= 1, "lifting the laptop is not a row of knocks")
    check(hear(readings(8, [], extra: { t in 0.05 * sin(t * 2 * .pi * 60) })).count <= 1, "a loud bass note is not a row of knocks (\(hear(readings(8, [], extra: { t in 0.05 * sin(t * 2 * .pi * 60) })).count))")
    check(hear(readings(3, [Bump(t: 1, side: 1, force: 0.2, ring: 9, decay: 0.2)])).isEmpty, "a slow push is not a knock")
    var broken = KnockEar(); check(broken.hear([.nan, 0, 0], [0, 0, 0], at: 0) == nil && broken.hear([0], [], at: 0) == nil, "broken readings are skipped")

    func some(_ side: Double, _ n: Int) -> [[Double]] {
        (0..<n).compactMap { _ in hear(readings(1.2, [Bump(t: 0.6 + Double.random(in: 0...0.1, using: &rng), side: side, force: .random(in: 0.1...0.6, using: &rng), ring: .random(in: 70...110, using: &rng), decay: .random(in: 0.005...0.012, using: &rng))])).first?.marks }
    }
    let l = some(-1, 8), r = some(1, 8)
    guard let m = KnockModel(left: l, right: r) else { check(false, "learns from 8 each"); return false }
    let right = some(1, 60).map(m.side), left = some(-1, 60).map(m.side)
    let good = right.filter { $0 == .right }.count + left.filter { $0 == .left }.count, wrong = right.filter { $0 == .left }.count + left.filter { $0 == .right }.count
    check(good >= 114 && wrong == 0, "made up knocks: \(good) of 120 on the right side, \(wrong) wrong")
    check(KnockModel.trust(left: l, right: r) > 0.9 && KnockModel.trust(left: some(1, 8), right: some(1, 8)) < 0.8, "taught with one side only, it says it is not sure")
    check(KnockModel(left: [], right: r) == nil && KnockModel(left: l, right: [[1, 2]]) == nil, "too little to learn from is refused")
    check(m.side(m.middle) == nil, "a knock in the middle is neither")
    check((try? JSONDecoder().decode(KnockModel.self, from: JSONEncoder().encode(m))) == m, "what it learnt survives the file")

    // counting
    var c = KnockConfig(); c.layouts = [KnockLayout(actions: ["R1": PadAction(.mute), "R2": PadAction(.next), "L1": PadAction(.lock), "R2+": PadAction(.nextLook)]), KnockLayout(app: "a", name: "A", actions: ["R2": PadAction(.reload)])]
    func count(_ k: [(KnockSide, Double)], held: Bool = false) -> [(KnockKey, Double)] {
        var n = KnockCount(), out: [(KnockKey, Double)] = [], q = k[...]
        for i in 0..<400 { let t = Double(i) / 100
            if let f = q.first, f.1 <= t { q = q.dropFirst(); if let x = n.add(f.0, held: held, at: t, more: { c.waits(after: $0, app: nil) }) { out.append((x, t)) } }
            if let x = n.quiet(at: t) { out.append((x, t)) } }
        return out
    }
    check(count([(.right, 1), (.right, 1.2)]).map(\.0) == [KnockKey(side: .right, count: 2)], "two right")
    check(count([(.left, 1)]).first.map { $0.1 < 1.02 } == true, "a left knock acts at once, nothing longer is set there")
    check(count([(.right, 1)]).first.map { $0.1 > 1.4 && $0.0.count == 1 } == true, "a right one waits to see if a second follows")
    check(count([(.right, 1), (.left, 1.2)]).isEmpty, "left and right mixed: nothing")
    check(count([(.right, 1), (.right, 2)]).map(\.0.count) == [1, 1], "too far apart: two single ones")
    check(c.action(KnockKey(side: .right, count: 2), app: "a")?.kind == .reload && c.action(KnockKey(side: .right, count: 1), app: "a")?.kind == .mute && c.action(KnockKey(side: .right, count: 2, held: true), app: nil)?.kind == .nextLook, "per app, else for all; with the key held it is another one")
    print("knock, failures", bad)
    return bad == 0
}

/// `--photo-pad <outdir>`: the indicator in every state, as it is drawn on screen.
@MainActor func photoPad(_ out: URL) -> Bool {
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var l = PadLayout(shapes: PadDrawing.starters); l.buttons = [.item, .shotArea, .showDesktop, .playPause, .mute].map { PadButton(PadAction($0, $0 == .item ? "/System/Applications/Notes.app" : "")) }
    let circle = PadDrawing.circle(from: 1.5, clockwise: true)
    let states: [(String, PadHintState)] = [("volume", .slider(.right, l.right, 0.62, 0)), ("brightness-0", .slider(.left, l.left, 0, 0)), ("skip", .slider(.bottom, l.bottom, nil, 1)), ("buttons", .buttons(3)), ("line", .line(Array(circle.prefix(26)))),
                                            ("unknown", .unknown(PadDrawing.path([(0.2, 0.3), (0.8, 0.6)]))), ("shape", .ran(PadAction(.missionControl), ("Circle", circle))), ("ran", .ran(PadAction(.shotArea), nil)), ("long", .ran(PadAction(.shortcut, "A Shortcut with an unreasonably long name that goes on"), nil))]
    var good = 0
    for place in [PadHint.notch, .bottom, .pad] {
        for (name, s) in states {
            let m = PadHintModel(); m.layout = l; m.place = place; m.state = s; m.shown = true
            let r = ImageRenderer(content: PadHintView(model: m).frame(width: 520, height: 300).background(Color(red: 0.2, green: 0.26, blue: 0.42))); r.scale = 2
            guard let cg = r.cgImage, let d = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { continue }
            if (try? d.write(to: out.appendingPathComponent("\(place.rawValue)-\(name).png"))) != nil { good += 1 }
        }
    }
    print("indicator pictures: \(good) of \(states.count * 3)")
    return good == states.count * 3
}
