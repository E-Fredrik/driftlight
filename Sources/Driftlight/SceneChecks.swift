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
                let originals = layers.filter { $0.superlayer?.name != "readings" }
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
