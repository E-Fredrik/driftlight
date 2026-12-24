import AppKit
import QuartzCore

/// Inspect model layers without opening a window or needing a running music player.
func testScenes() -> Bool {
    var failures = 0, checks = 0
    func check(_ ok: Bool, _ label: String) {
        checks += 1
        if !ok {
            failures += 1
            if failures <= 12 { print("scene check failed", label) }
        }
    }
    func descendants(_ parent: CALayer) -> [CALayer] {
        (parent.sublayers ?? []).flatMap { [$0] + descendants($0) }
    }
    let samples = [
        ("星が降る夜", "Hoshi ga furu yoru", "A night of falling stars"),
        ("夜", "Yoru", ""),
        ("光", "", "Light"),
        ("One", "", ""),
        ("空の向こうへ", String(repeating: "Sora no mukō e ", count: 8),
          String(repeating: "Beyond the sky and over the quiet water ", count: 4))
    ]
    check(LyricStage.delivery([0, 0.15, 0.32, 2], tempo: .mid) == .hype, "fast delivery")
    check(LyricStage.delivery([0, 0.8, 1.6, 2], tempo: .hype) == .chill, "slow delivery")
    check(LyricStage.delivery([], tempo: .mid) == .mid, "missing timing")
    check(LyricStage.delivery([0, 0, 0, 0], tempo: .mid) == .mid, "duplicate timing")
    for id in ["vinyl", "sakura", "metro", "eclipse", "fireflies", "equalizer"] {
        check(Look(rawValue: id)?.isAlbum == true, "missing album look \(id)")
    }
    for look in Look.allCases where look != .classic {
        for mode in Backdrop.allCases {
            for (index, sample) in samples.enumerated() {
              autoreleasepool {
                let scene = LookScene()
                let size = index == 4 ? CGSize(width: 1024, height: 640) : CGSize(width: 1512, height: 982)
                scene.host.frame = CGRect(origin: .zero, size: size)
                let context = LookContext(size: size, insets: NSEdgeInsets(top: 40, left: 0, bottom: 70, right: 0),
                                          scale: 2, mode: mode, accent: .systemTeal, palette: [],
                                          reduce: index == 0, history: [], cover: nil, calm: index != 2 && index != 4, edit: index == 2)
                let (line, roman, english) = sample
                scene.show(look, context, line, "", [], roman: roman, trans: english, born: CACurrentMediaTime())
                let layers = descendants(scene.host).compactMap { $0 as? LyricText }
                let safe = CGRect(x: 0, y: 70, width: size.width, height: size.height - 110)
                let originals = layers.filter { $0.superlayer?.name != "readings" && $0.name != "bleed" }
                if look == .arcade {
                    check(descendants(scene.host).contains { $0.name == "pixelWord" && $0.contents != nil }, "pixel lyric")
                } else {
                    check(!originals.isEmpty, "\(look) missing lyrics")
                }
                for layer in originals where look != .marquee && look != .karaoke {
                    let r = layer.convert(layer.bounds.insetBy(dx: layer.room, dy: layer.room), to: scene.host)
                    check(safe.insetBy(dx: -1, dy: -1).contains(r), "\(look) \(mode) main text outside safe area")
                }
                let readings = layers.filter { $0.superlayer?.name == "readings" }
                check(readings.count == [roman, english].filter { !$0.isEmpty }.count, "\(look) row count")
                for text in [roman, english] where !text.isEmpty {
                    let label = "\(look) \(mode) \(text)"
                    guard let row = layers.first(where: { $0.text.string == text }) else {
                        check(false, label); continue
                    }
                    let rect = row.convert(row.bounds.insetBy(dx: row.room, dy: row.room), to: scene.host)
                    check(safe.contains(rect), label + " out of bounds")
                    check(row.superlayer?.backgroundColor == nil, label + " boxed")
                }
                if look == .orbit && index == 4 {
                    let turns = descendants(scene.host).compactMap { $0.animation(forKey: "turn") as? CAKeyframeAnimation }
                    for turn in turns { check(turn.keyTimes?.last == 1, "orbit ends early") }
                }
                if look.isAlbum || look.stacks {
                    scene.retime([-0.4, 0.2, 0.5])
                    if look.stacks {
                        for n in 0..<5 {
                            scene.show(look, context, "Line \(n)", "", [], born: CACurrentMediaTime())
                        }
                        let count = scene.host.sublayers?.last?.sublayers?.last?.sublayers?.filter { $0.name == "phrase" && $0.opacity > 0 }.count ?? 0
                        check(count == (context.reduce ? 1 : 3), "\(look) retained \(count) cards")
                    }
                    scene.hide()
                }
              }
            }
        }
    }
    // The next line waits beside the current one, never under it.
    var announced = Set<Look>()
    for look in Look.allCases where look != .classic && !look.usesVideo && look != .page {  // on the page the next line is simply the text that follows
        for line in ["Go", "Hello again", "Would you stay one more night?", "And every single evening I keep walking all the way back to your door"] {
            for mode in [Backdrop.wallpaper, .takeover] { for (size, calm) in [(CGSize(width: 1512, height: 982), true), (CGSize(width: 1080, height: 1920), false)] {
              autoreleasepool {
                let scene = LookScene()
                scene.host.frame = CGRect(origin: .zero, size: size)
                scene.show(look, LookContext(size: size, insets: NSEdgeInsets(top: 40, left: 0, bottom: 70, right: 0), scale: 1, mode: mode, accent: .systemOrange, palette: [], reduce: false,
                                             history: ["Before that"], cover: nil, calm: calm), line, "Zebra quartz jumps", [], born: CACurrentMediaTime())
                var now: [CGRect] = [], next: [CGRect] = []
                let level = scene.shownLine?.sublayers?.first ?? scene.host  // measured along the line, which may be tilted
                let words = Set(lyricTokens(line).map { $0.text.lowercased() })
                func walk(_ l: CALayer, _ waiting: Bool) {
                    let waiting = waiting || l.name == "next"
                    if let t = l as? LyricText {
                        let ink = t.text.size(), box = t.bounds.insetBy(dx: t.room, dy: t.room), text = t.text.string.lowercased()
                        let r = t.convert(CGRect(x: box.midX - min(ink.width, box.width) / 2, y: box.midY - ink.height * 0.3, width: min(ink.width, box.width), height: ink.height * 0.6), to: level)
                        if waiting || ["zebra", "quartz", "jumps"].contains(where: text.contains) { next.append(r) } else if words.contains(text) || text == line.lowercased() { now.append(r) }
                    } else if l.name == "pixelWord" || (l.name == "next" && l.contents != nil) { let r = l.convert(l.bounds, to: level); if waiting { next.append(r) } else { now.append(r) } }
                    l.sublayers?.forEach { walk($0, waiting) }
                }
                walk(scene.host, false)
                if !next.isEmpty { announced.insert(look) }
                let hidden = next.contains { n in now.contains { let i = $0.intersection(n); return !i.isNull && i.width * i.height > n.width * n.height * 0.02 } }
                check(!hidden, "\(look) \(mode) \(Int(size.width)): the next line is under \"\(line.prefix(16))\"")
                scene.hide()
              }
            } }
        }
    }
    check(announced.count >= 8, "looks with a next line: \(announced.map(\.rawValue).sorted())")
    // Shouted lines: recognised, big, and over the scenery the look already had.
    let wasTempo = LyricStage.tempo, wasTitle = LyricStage.title
    LyricStage.tempo = .mid; LyricStage.title = "rude"
    for yes in ["RUDE!", "Rude", "(Rude!)", "Stop!", "Get out!", "NO", "Rude, rude, rude", "비켜!"] { check(LyricStage.isShout(yes), "a shout: \(yes)") }
    for no in ["", "!", "Ooh", "La la la", "Yeah!", "Walking home tonight", "Hello", "I", "Baby come back to me now!"] { check(!LyricStage.isShout(no), "not a shout: \(no)") }
    check(LyricStage.isShout("Hello", loud: true) && !LyricStage.isShout("Mmm", loud: true) && !LyricStage.isShout("Hello there", loud: true), "one word in a loud part")
    check(!LyricStage.isShout("WALKING HOME", capitals: true) && LyricStage.isShout("WALKING HOME"), "a song written in capitals")
    LyricStage.tempo = .chill; check(!LyricStage.isShout("Rude") && !LyricStage.isShout("Hello", loud: true) && LyricStage.isShout("RUDE!"), "calm songs")
    LyricStage.tempo = wasTempo; LyricStage.title = wasTitle
    for look in Look.allCases where !look.usesVideo {
        for (kind, line) in ["RUDE!", "Get out!", "Unbelievable!", "Stop stop stop stop!"].enumerated() {
            for (size, mode) in [(CGSize(width: 1512, height: 982), Backdrop.takeover), (CGSize(width: 1080, height: 1920), .wallpaper), (CGSize(width: 1512, height: 982), .card)] {
              autoreleasepool {
                let scene = LookScene()
                scene.host.frame = CGRect(origin: .zero, size: size)
                var c = LookContext(size: size, insets: NSEdgeInsets(top: 40, left: 0, bottom: 70, right: 0), scale: 1, mode: mode, accent: .systemOrange, palette: [.systemOrange], reduce: kind == 3 && mode == .card, history: [], cover: nil)
                if look == .classic { scene.classicBackdrop(size: size, mode: mode, accent: .systemOrange, cover: nil, visible: true) } else { scene.show(look, c, "Before that", "", [], born: CACurrentMediaTime()) }
                let card = scene.host.sublayers?.last
                c.hit = kind
                scene.show(look, c, line, "", [], born: CACurrentMediaTime())
                if look != .classic || mode == .takeover { check(scene.host.sublayers?.last === card, "\(look) \(mode) keeps its scenery under a hit") }
                let real = descendants(scene.shownLine ?? CALayer()).compactMap { $0 as? LyricText }.filter { $0.name != "bleed" }
                let boxes = real.map { $0.convert($0.bounds.insetBy(dx: $0.room, dy: $0.room), to: scene.host) }, all = boxes.reduce(CGRect.null) { $0.union($1) }
                check(real.map(\.text.string).joined().filter(\.isLetter) == line.uppercased().filter(\.isLetter), "\(look) \(mode) hit \(kind) has every letter")
                check(CGRect(origin: .zero, size: size).contains(all) && all.width > size.width * (mode == .card ? 0.22 : 0.45), "\(look) \(mode) hit \(kind) is big and on the screen: \(all)")
                scene.retime([0, 0.4, 0.8, 1.2, 1.6].suffix(lyricTokens(line).count + 1))
                c.hit = nil
                if look != .classic { scene.show(look, c, "After that", "", [], born: CACurrentMediaTime()); check(scene.shownLook == look && scene.host.sublayers?.last === card, "\(look) \(mode) goes on after a hit") }
                scene.hide()
              }
            }
        }
    }
    // Use a real bitmap as the label and exercise narrow and wide display layouts.
    let cover = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()
    for look in Look.allCases where look.isAlbum || look.stacks || [.orbit, .stars, .ribbon, .glass].contains(look) {
        for mode in [Backdrop.wallpaper, .takeover] {
            let size = mode == .takeover ? CGSize(width: 1920, height: 810) : CGSize(width: 800, height: 1100)
            let scene = LookScene()
            scene.host.frame = CGRect(origin: .zero, size: size)
            let c = LookContext(size: size, insets: NSEdgeInsets(top: 50, left: 40, bottom: 60, right: 8),
                                scale: 2, mode: mode, accent: .systemPink, palette: [.systemPink, .systemTeal],
                                reduce: false, history: ["First line"], cover: cover, calm: false)
            let line = "灯りの消えた街を歩くと星が見える"
            let times = (0...lyricTokens(line).count).map { Double($0)*0.22 }
            scene.show(look, c, line, "", times, roman: "Akari no kieta machi o aruku to hoshi ga mieru",
                       trans: "Stars come into view as I walk through the darkened streets", born: CACurrentMediaTime())
            let safe = CGRect(x: 40, y: 60, width: size.width-48, height: size.height-110)
            for l in descendants(scene.host).compactMap({ $0 as? LyricText }) {
                let rect = l.convert(l.bounds.insetBy(dx: l.room, dy: l.room), to: scene.host)
                check(safe.contains(rect), "\(look) long lyric outside safe area")
            }
            if look == .equalizer && mode == .takeover {
                let bars = descendants(scene.host).compactMap { $0.name == "spectrumBar" ? $0 as? CAShapeLayer : nil }
                check(bars.count == 48, "spectrum bars")
                scene.audio([])
                scene.audio([0.8])
                scene.audio([0, 0.3, 2])
                check(bars.allSatisfy { (0...1).contains($0.strokeEnd) && $0.animation(forKey: "strokeEnd") == nil }, "live spectrum")
            }
            scene.retime(times.map { $0-0.5 })
            scene.hide()
        }
    }
    // Over the wallpaper a look fills the screen like the takeover: its lyrics travel, and what belongs to the screen stays at the edges.
    for look in Look.allCases where look != .classic && !look.usesVideo && !look.stacks && look != .subtitle && look != .cuts {
        for mode in [Backdrop.wallpaper, .takeover] {
            autoreleasepool {
                let scene = LookScene(), size = CGSize(width: 1512, height: 982)
                scene.host.frame = CGRect(origin: .zero, size: size)
                let c = LookContext(size: size, insets: NSEdgeInsets(top: 38, left: 0, bottom: 70, right: 0), scale: 1, mode: mode, accent: .systemPink,
                                    palette: [], reduce: false, history: [], cover: nil)
                var spots: [CGRect] = []
                for n in 0..<20 {  // positions are random: enough lines that a few alike do not look like standing still
                    scene.show(look, c, "Walking home \(n)", "", [], born: CACurrentMediaTime())
                    let phrase = descendants(scene.host).last { $0.name == "phrase" }!
                    var box = CGRect.null
                    for l in descendants(phrase) where (l as? LyricText)?.text.string.lowercased() == "walking" && l.name != "bleed" || l.name == "pixelWord" {
                        box = box.union(l.convert(l.bounds, to: scene.host))
                    }
                    if !box.isNull { spots.append(box) }
                    guard look == .arcade else { continue }
                    let hud = descendants(scene.host).last { $0.name == "hud" }!, parts = (hud.sublayers ?? []).map { $0.convert($0.bounds, to: scene.host) }
                    check(parts.map(\.minX).min()! < size.width * 0.05 && parts.map(\.maxX).max()! > size.width * 0.95, "arcade score not at the edges, \(mode)")
                    check(!parts.contains { $0.intersects(box) }, "arcade lyric over the score, \(mode)")
                }
                let xs = spots.map(\.midX), ys = spots.map(\.midY)
                if let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() {
                    check(max((x1 - x0) / size.width, (y1 - y0) / size.height) > 0.1, "\(look) \(mode) lyrics stay in one place")
                } else { check([.letters, .cutout, .terminal, .flap].contains(look), "\(look) \(mode) word not found") }  // drawn letter by letter
                scene.hide()
            }
        }
    }
    // The code editor: every word is typed once and in order, a line always gives the same code, and the camera keeps the cursor in view.
    for line in ["RUDE!", "I'm walking home", "They keep on dancing in the rain and snow", "99 problems", "♪", "\"Quoted\" words, (all) of them", "星が降る夜に歩いて帰る", "نور القمر", "Supercalifragilisticexpialidocious yes", String(repeating: "on and ", count: 20)] {
        for cols in [14, 30, 60] {
            let rows = LookScene.codeRows(line, cols: cols), n = lyricTokens(line).count
            check(rows.flatMap { $0 }.compactMap(\.word) == Array(0..<n) && rows.allSatisfy { $0.contains { !$0.s.isEmpty } }, "code words of \(line.prefix(20))")
            check(rows == LookScene.codeRows(line, cols: cols) && rows.joined().map(\.s).joined().filter { $0 == "\"" }.count % 2 == 0, "code of \(line.prefix(20)) is whole")
        }
        for (size, mode) in [(CGSize(width: 1512, height: 982), Backdrop.takeover), (CGSize(width: 1080, height: 1920), .wallpaper), (CGSize(width: 2560, height: 1080), .wallpaper), (CGSize(width: 1512, height: 982), .card)] { for calm in [true, false] { autoreleasepool {
            let scene = LookScene(), n = lyricTokens(line).count
            scene.host.frame = CGRect(origin: .zero, size: size)
            var c = LookContext(size: size, insets: NSEdgeInsets(top: 38, left: 0, bottom: 70, right: 0), scale: 1, mode: mode, accent: .systemPink, palette: [], reduce: false, history: [], cover: nil, calm: calm)
            for turn in 0..<2 {
                scene.show(.code, c, line, "Next one", (0...n).map { Double($0) * 0.3 + 0.2 }, born: CACurrentMediaTime())
                let seen = scene.cursorOnScreen(), box = mode == .card ? CGRect(x: 0, y: 0, width: size.width * 0.6, height: size.height * 0.7) : CGRect(origin: .zero, size: size)
                check(!seen.isEmpty && seen.allSatisfy(box.contains), "camera loses the cursor: \(line.prefix(16)) \(mode) \(Int(size.width)) calm \(calm) turn \(turn): \(seen.first { !box.contains($0) } ?? .zero)")
                c.history = [line]
            }
            scene.retime((0...n).map { Double($0) * 0.3 - 0.6 }); check(scene.shownLine != nil, "code after a clock correction")
            scene.hide()
        } } }
    }
    do {  // giant words that are not on screen yet must not hold pictures: this look once took 600 MB
        let scene = LookScene(), size = CGSize(width: 1800, height: 1169)
        scene.host.frame = CGRect(origin: .zero, size: size)
        let c = LookContext(size: size, insets: NSEdgeInsets(top: 38, left: 0, bottom: 70, right: 0), scale: 2, mode: .wallpaper, accent: .systemPink,
                            palette: [], reduce: false, history: [], cover: nil)
        scene.show(.solo, c, "Walking home in the rain again tonight", "", (0...7).map { Double($0) * 0.4 }, born: CACurrentMediaTime())
        let drawn = descendants(scene.host).compactMap { $0 as? LyricText }.filter { !$0.held }
        let bytes = drawn.reduce(0) { $0 + $1.bounds.width * $1.contentsScale * $1.bounds.height * $1.contentsScale * 4 }
        check(bytes < 60_000_000, "solo draws \(Int(bytes / 1_000_000)) MB at once")
        scene.hide()
    }
    LyricStage.lookChoice = Look.classic.rawValue
    for mode in Backdrop.allCases {
        LyricStage.backdrop = mode
        let stage = LyricStage(frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let sample = samples[0]
        stage.show(sample.0, "", [], sample.1, sample.2)
        let rows = descendants(stage.layer!).compactMap { ($0 as? LyricText)?.text.string }
        check(rows.contains(sample.1) && rows.contains(sample.2), "Classic readings")
        stage.show("", "")
    }
    print("scene checks", checks, "failures", failures)
    return failures == 0
}
