import AppKit
import AVFoundation
import WebKit
import IOKit.ps
import ImageIO
import NaturalLanguage
import Translation
import SwiftUI
import SystemData

// MARK: - Library (Wallpaper Engine compatible project.json folders)

struct Item {
    let dir: URL, title: String, type: String, file: String
    var tags: [String] = []  // genre and age rating, when the project names them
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
        return Item(dir: dir, title: j["title"] as? String ?? dir.lastPathComponent, type: type, file: file,
                    tags: (j["tags"] as? [String] ?? []) + [j["contentrating"] as? String].compactMap { $0 })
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

extension NSScreen {
    var displayID: CGDirectDisplayID? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
}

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
    private(set) var room: RoomView?  // the vinyl room as the desktop
    var item: Item?
    var playing = false
    var covered = false  // an app window fills this screen (only tracked when that setting is on)
    var home: NSScreen

    init(screen: NSScreen) {
        home = screen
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
        stage.scene.desktop = self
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

    /// Ends playback for good. Closing the window alone leaves the player and its decoder behind.
    func retire() {
        playing = false; guardObs = nil
        looper?.disableLooping(); looper = nil
        (pv.pl.player as? AVQueuePlayer)?.pause(); (pv.pl.player as? AVQueuePlayer)?.removeAllItems()
        pv.pl.player = nil
        web?.removeFromSuperview(); web = nil
        stage.scene.hide()
        setRoom(false, touch: false)
        close()
    }

    /// The vinyl room instead of the wallpaper. The wallpaper is not played behind it.
    func setRoom(_ on: Bool, touch: Bool) {
        if on, room == nil { let r = RoomView(frame: pv.frame); r.autoresizingMask = [.width, .height]; contentView!.addSubview(r, positioned: .below, relativeTo: stage); room = r }
        if !on { room?.removeFromSuperview(); room = nil }
        room?.touch = touch
    }

    /// Live wallpaper off: only the lyrics are drawn, over the Mac's own desktop picture.
    func clear() { isOpaque = false; backgroundColor = .clear }

    func setPlaying(_ on: Bool) {
        guard on != playing else { return }
        playing = on
        if let p = pv.pl.player { on ? p.play() : p.pause() }
        if let w = web, let it = item {  // blank page = zero JS/GPU work while paused
            if on { w.loadFileURL(it.fileURL, allowingReadAccessTo: it.dir) } else { w.load(URLRequest(url: URL(string: "about:blank")!)) }
        }
    }

    func setLyric(_ cur: String, _ next: String, _ delays: [Double] = [], _ roman: String = "", _ trans: String = "") { stage.show(cur, next, delays, roman, trans) }
    func retime(_ delays: [Double]) { stage.retime(delays) }
}

/// Every piece of lyric text is drawn by this layer. It is `room` bigger than the text on all sides, so descenders,
/// accents, outlines and fallback fonts (Thai, Devanagari, emoji) are never cut. Do not use CATextLayer for lyrics: it
/// cuts anything outside its box. `Driftlight --test-glyphs` (run by build.sh) checks this.
final class LyricText: CALayer {
    var text = NSAttributedString()
    var room: CGFloat = 0
    /// No picture while true. A giant word costs 10 MB or more, so words that cannot be seen yet are not drawn.
    var mark: CGColor? { didSet { setNeedsDisplay() } }  // a highlighter behind the word, as big as the word (a layer background would fill the spare room too)
    weak var echo: LyricText?  // a copy on another screen, see `twin`
    var held = false { didSet { echo?.held = held; if held { contents = nil } else if oldValue { setNeedsDisplay() } } }
    private static let mostPixels: CGFloat = 3_000_000  // 12 MB; only words of about 300 points and up reach it

    /// `box` is where the text itself goes, in the parent's coordinates.
    convenience init(_ text: NSAttributedString, box: CGRect, align: NSTextAlignment = .left, scale: CGFloat) {
        self.init()
        let a = NSMutableAttributedString(attributedString: text)
        let para = NSMutableParagraphStyle()
        para.alignment = align
        a.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: a.length))
        self.text = a
        var size: CGFloat = 0
        a.enumerateAttribute(.font, in: NSRange(location: 0, length: a.length)) { f, _, _ in size = max(size, (f as? NSFont)?.pointSize ?? 0) }
        // marks can reach past the font's line (stacked accents): add however far the real glyph outlines stick out
        let line = CTLineCreateWithAttributedString(a)
        var asc: CGFloat = 0, desc: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &asc, &desc, nil)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        room = ceil(min(size * 0.5, 50 + size * 0.1) + max(0, ink.maxY - asc, -desc - ink.minY))
        frame = box.insetBy(dx: -room, dy: -room)
        contentsScale = min(scale, max(1, sqrt(Self.mostPixels / max(1, bounds.width * bounds.height))))
        setNeedsDisplay()
    }
    override init() { super.init() }
    override init(layer: Any) {
        super.init(layer: layer)
        if let o = layer as? LyricText { text = o.text; room = o.room; mark = o.mark }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func display() { if !held { super.display() } }
    override func draw(in ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        if let mark {
            let box = bounds.insetBy(dx: room, dy: room), r = box.insetBy(dx: -box.height * 0.05, dy: box.height * 0.1)
            ctx.setFillColor(mark); ctx.addPath(CGPath(roundedRect: r, cornerWidth: r.height * 0.2, cornerHeight: r.height * 0.2, transform: nil)); ctx.fillPath()
        }
        text.draw(with: bounds.insetBy(dx: room, dy: room), options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Glyph clipping check (--test-glyphs)

/// Builds real lyric lines and draws every text layer twice: at its own size and on a much larger canvas. Fewer lit
/// pixels in the first means letters are cut. Also fails on a CATextLayer, too little height for the text, or a sweep
/// mask smaller than its word. Returns false on any of these.
func testGlyphs() -> Bool {
    func ink(_ t: LyricText, spare: CGFloat) -> Int {
        let c = LyricText(layer: t)
        c.room = t.room + spare
        c.bounds = t.bounds.insetBy(dx: -spare, dy: -spare)
        let w = Int(ceil(c.bounds.width)), h = Int(ceil(c.bounds.height))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: -c.bounds.minX, y: -c.bounds.minY)
        c.draw(in: ctx)
        let px = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        return (0..<(w * h)).reduce(0) { $0 + (px[$1 * 4 + 3] > 127 ? 1 : 0) }
    }
    func all(_ l: CALayer) -> [CALayer] { [l] + (l.sublayers ?? []).flatMap(all) }
    let long = "You're so soft, nothin' 'bout you ever hurts me (nothin' 'bout you ever hurts me)"
    let samples = [("soft", long), ("jumping", "(jumping) ÄÉ gqpyj"), ("", "RUDE!"), ("", "กุ้งปิ้ง ที่นี่"),
                   ("", "你好 世界 gjy"), ("", "مرحبا بكم"), ("", "नमस्ते दुनिया"), ("love", "love \u{1F496} you"), ("", "Z\u{351}\u{36B}\u{343}a\u{316}\u{317}lgo")]
    var bad = 0, total = 0
    LyricStage.lookChoice = "classic"  // this check is about the classic layers; looks draw with their own LyricText
    func fail(_ why: String, _ width: Double, _ line: String) { bad += 1; print("CUT width \(Int(width)) \(line): \(why)") }
    for width in [200.0, 800.0, 1512.0, 2560.0, 3840.0] {
        for (title, line) in samples {
            LyricStage.title = title
            let stage = LyricStage(frame: NSRect(x: 0, y: 0, width: width, height: width * 0.62))
            stage.show(line, line, line.split(separator: " ").indices.map { Double($0) } + [99], line, line)
            for l in all(stage.layer!) {
                if l is CATextLayer { fail("CATextLayer used", width, line) }
                guard let t = l as? LyricText else { continue }
                if let m = t.mask, !m.frame.contains(t.bounds.insetBy(dx: t.room, dy: 0)) { fail("sweep mask smaller than the text", width, line) }
                total += 1
                let inner = t.bounds.insetBy(dx: t.room, dy: t.room)
                let need = t.text.boundingRect(with: NSSize(width: inner.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height
                if inner.height < need - 0.5 { fail("\(t.text.string) needs height \(need), has \(inner.height)", width, line) }
                let own = ink(t, spare: 0), full = ink(t, spare: 300)
                if Double(own) < Double(full) * 0.999 { fail("\(t.text.string) lost \(full - own) px", width, line) }
            }
        }
    }
    print("glyph check: \(total) text layers, \(bad) problems")
    return total > 0 && bad == 0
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
    /// Fill inside each word as it is sung, with a hard edge (no lit region ahead of it). When off a word lights up whole
    /// when it starts, which cannot run ahead of a held or stretched word.
    static var sweep = true
    /// Kick and shake the lyrics themselves on beats, landings and sung words. Off by default.
    static var thump = false
    static var title = ""  // the playing song's title, letters only
    /// "auto" rotates looks every few lines; otherwise a `Look` raw value ("classic" = this stage's own animation).
    static var lookChoice = "auto"
    static var backdrop = Backdrop.takeover
    static var cover: CGImage?  // album art of the playing song (Spotify), for looks that use it
    private var loud: Float = 0, avgLoud: Float = 0, bright: Float = 0.4, everLoud = false  // the music's mood: smoothed level, long-run level, and where the energy sits (0 bass .. 1 treble)
    let scene = LookScene()
    private var lineHistory: [String] = [], histTitle = ""
    /// What changes the look: with several screens it is shared, so they all show the same look and accent.
    final class LookDirector { var look = Look.classic, left = 0, lastCur = "", song = "", videoTurn = 0, accent: NSColor?, bag: [Look] = [], hitLine = "", hit: Int?, hits = 0 }
    static let sharedDirector = LookDirector()
    private let ownDirector = LookDirector()
    static var syncScreens = true
    static var calm = true  // looks use gentle motion: no zoom, beat pulses, flicker or spins
    private var director: LookDirector { Self.syncScreens ? Self.sharedDirector : ownDirector }
    /// The next redraw of the same line picks another look.
    func skipLook() { director.left = 0; director.lastCur = "" }
    func resetLocalRotation() { ownDirector.song = ""; ownDirector.left = 0; ownDirector.bag = [] }
    private var sungForce: CGFloat = 1  // extra hit for a shout line

    /// Looks that fit the music right now. Tempo says how fast it is, the level against the song's own average says whether
    /// this is a quiet verse or a loud chorus, and where the energy sits (bass or treble) says dark or bright.
    private func pool(_ tempo: Tempo) -> [Look] {
        let quiet = everLoud && (loud < 0.1 || (avgLoud > 0.05 && loud < avgLoud * 0.55))
        let loudPart = avgLoud > 0.05 && loud > avgLoud * 1.25
        let calmLooks: [Look] = [.sakura, .fireflies, .eclipse, .vinyl, .nocturne, .tide, .hush, .contact, .polaroid, .arc, .marker, .classic, .prism, .solo, .rise, .subtitle, .page, .terminal, .code, .depth, .neon, .film, .glass, .fog, .letter, .stars, .bubbles, .aurora, .ink, .sheet, .chalk, .papercut]
        if quiet { return calmLooks }
        switch tempo {
        case .chill: return calmLooks + [.billboard, .karaoke, .cutout, .flow, .frame, .poster, .orbit, .ribbon, .marquee, .rhyme, .tunnel, .neonsign]
        case .mid: return [.metro, .vinyl, .fireflies, .equalizer, .tide, .hush, .contact, .cadence, .classic, .marker, .prism, .cuts, .arc, .billboard, .collage, .solo, .rise, .stretch, .drop, .ramp, .warp, .code, .comic, .letters, .karaoke, .cutout, .tiles, .pop, .flow, .poster, .sticker, .glass, .orbit, .ribbon, .flap, .arcade, .lava, .neonsign, .sheet, .frame, .echo, .rhyme, .marquee, .neon, .depth, .tunnel, .film, .stars, .ink]
        case .hype: return loudPart ? [.code, .equalizer, .metro, .cadence, .cuts, .prism, .solo, .collage, .drop, .stretch, .ramp, .warp, .billboard, .classic, .pop, .echo, .tunnel, .tiles, .letters, .frame, .comic, .sticker, .poster, .arcade, .flap, .ribbon, .lava] : [.code, .metro, .vinyl, .equalizer, .cadence, .contact, .cuts, .collage, .solo, .drop, .stretch, .ramp, .warp, .billboard, .rise, .classic, .arc, .pop, .letters, .karaoke, .cutout, .comic, .flow, .sticker, .poster, .orbit, .arcade, .flap, .ribbon, .lava, .neonsign, .papercut]
        }
    }

    /// Auto puts every look in a shuffled bag and takes them in turn, so all of them come round; the music's mood only
    /// decides which of the looks still in the bag goes next.
    private func nextLook(_ dir: LookDirector, reel: Bool, tempo: Tempo) -> Look {
        let off = Set(UserDefaults.standard.stringArray(forKey: "autoOff") ?? [])
        var allowed = Look.allCases.filter { !off.contains($0.rawValue) }
        if allowed.isEmpty { allowed = Look.allCases.filter { !$0.usesVideo } }  // every box unticked: play them all rather than none, but never a video look
        let available = VideoLibrary.shared.url != nil
        if VideoLibrary.shared.nativeSource == nil { allowed.removeAll { $0.needsCopy } }
        let videoLooks = allowed.filter { $0.usesVideo }
        if available && !videoLooks.isEmpty {
            let choose = dir.videoTurn % 3 == 0
            dir.videoTurn += 1
            if choose {
                let preferred: Look = tempo == .hype ? .videoPop : tempo == .chill ? .film : .videoFocus
                let candidates = videoLooks.filter { $0 != dir.look }
                return candidates.contains(preferred) ? preferred : candidates.randomElement() ?? videoLooks[0]
            }
        }
        if !available {
            let alternatives = allowed.filter { !$0.usesVideo }
            if !alternatives.isEmpty { allowed = alternatives }
        }
        dir.bag.removeAll { !allowed.contains($0) }
        if dir.bag.isEmpty { dir.bag = allowed.shuffled() }
        let fits = pool(tempo)
        let usable = dir.bag.filter { $0 != dir.look && !(reel && $0 == .classic) }
        let pick = usable.first(where: { fits.contains($0) }) ?? usable.first ?? dir.bag[0]
        dir.bag.removeAll { $0 == pick }
        return pick
    }

    /// Accent colour nudged to the feel: softer for chill songs, more saturated for hype ones.
    private func tinted(_ c: NSColor) -> NSColor {
        guard let c = c.usingColorSpace(.sRGB) else { return c }
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        switch Self.tempo {
        case .chill: return NSColor(hue: h, saturation: sat * 0.75, brightness: b * 0.92, alpha: 1)
        case .mid: return c
        case .hype: return NSColor(hue: h, saturation: min(1, sat * 1.1 + 0.05), brightness: min(1, b * 1.05 + 0.03), alpha: 1)
        }
    }

    /// The look for this line: the menu's choice, or in auto mode one that changes every 3-5 lines and fits the music.
    private func pickLook(_ cur: String, tempo: Tempo) -> Look {
        if VinylRoom.shared.always { return .vinyl }
        let reel = Self.lookChoice == "reel"  // fast cuts: a new look every 1-2 lines
        let dedicated = Self.lookChoice == "musicVideo" && VideoLibrary.shared.url != nil  // a video look with no video is a black screen
        if Self.lookChoice != "auto" && !reel && !dedicated {
            let chosen = Look(rawValue: Self.lookChoice) ?? .classic
            if chosen.usesVideo && VideoLibrary.shared.url == nil { return .classic }
            return chosen.needsCopy && VideoLibrary.shared.nativeSource == nil ? .film : chosen  // YouTube's own player gives no frames to draw with
        }
        let dir = director
        let identity = (VideoLibrary.shared.song?.id ?? Self.title) + "|" + Self.lookChoice + "|" + (VideoLibrary.shared.url?.absoluteString ?? "")
        if dir.song != identity {
            dir.song = identity; dir.lastCur = ""; dir.left = 0; dir.accent = nil; dir.videoTurn = 0
            if dedicated { dir.look = .film }
            else if VideoLibrary.shared.url != nil {
                dir.look = nextLook(dir, reel: reel, tempo: tempo)
                dir.left = 5
            } else { dir.look = .classic }
        }
        if cur.isEmpty { return dir.look }
        if cur != dir.lastCur {
            dir.lastCur = cur
            dir.left -= 1
            if dir.left <= 0 {
                if dedicated {
                    let order: [Look]
                    if Self.backdrop != .card && VideoLibrary.shared.nativeSource != nil {
                        order = tempo == .hype ? [.videoPop, .videoFreeze, .videoPanels, .cadence, .videoLetters, .videoFocus, .videoBehind, .prism, .videoShot, .film]
                            : [.film, .videoBehind, .hush, .videoShot, .videoLetters, .videoFocus, .tide, .videoPanels, .videoFreeze, .videoPop]
                    } else if VideoLibrary.shared.nativeSource != nil {
                        order = Look.allCases.filter { $0.usesVideo }
                    } else {
                        order = tempo == .hype ? [.videoPop, .videoFocus, .film] : [.film, .videoFocus, .videoPop]
                    }
                    dir.look = order[dir.videoTurn % order.count]; dir.videoTurn += 1
                } else { dir.look = nextLook(dir, reel: reel, tempo: tempo) }
                dir.accent = tinted(Self.palette.first ?? Self.accents.randomElement()!)
                dir.left = dir.look.usesVideo ? 6 : dir.look.stacks ? 5 : reel ? 2 : tempo == .hype ? 3 : tempo == .chill ? 6 : 4
            }
        }
        return dir.look
    }

    private func noteHistory(_ cur: String) {
        if histTitle != Self.title { histTitle = Self.title; lineHistory = []; everLoud = false; loud = 0; avgLoud = 0 }
        guard !cur.isEmpty, lineHistory.last != cur else { return }
        lineHistory.append(cur)
        if lineHistory.count > 32 { lineHistory.removeFirst() }
    }

    static func bare(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter }) }

    /// A shout: at most three words that are all capitals ("RUDE!"), or that are the song's title on a song that is not chill.
    /// One word over and over counts as one. `loud`: the music is strong right now, so any single real word hits. `capitals`: the whole song
    /// is written in capitals, so they say nothing.
    static func isShout(_ line: String, loud: Bool = false, capitals: Bool = false) -> Bool {
        let words = lyricTokens(line).map { $0.text }.filter { !bare($0).isEmpty }, kinds = Set(words.map(bare))
        guard (1...3).contains(words.count) || (kinds.count == 1 && words.count <= 6), let one = kinds.first else { return false }
        if kinds.count == 1, isSound(one) { return false }
        if let end = line.trimmingCharacters(in: CharacterSet(charactersIn: " )]\"'”’")).last, "!！".contains(end) { return true }
        if loud, kinds.count == 1, tempo != .chill { return true }
        let caps = words.allSatisfy { let l = String($0.filter { $0.isLetter }); return l.count >= 2 && l == l.uppercased() && l != l.lowercased() }
        return (caps && !capitals) || (tempo != .chill && !title.isEmpty && words.allSatisfy { bare($0) == title })
    }
    /// "Ooh", "la la", "mm": sung, but not a word that hits.
    static func isSound(_ w: String) -> Bool { w != "no" && (["yeah", "yea", "whoa", "woah", "hey", "ayy", "ay"].contains(w) || (Set(w).count <= 2 && Set(w).isSubset(of: Set("ohaumnle")))) }
    static var powerHits = true
    /// Which way this line hits, or nil for an ordinary line. Kept by the director, so a redraw and every screen agree.
    private func powerHit(_ cur: String) -> Int? {
        let dir = director
        if dir.hitLine != cur {
            dir.hitLine = cur
            let capitals = lineHistory.count >= 6 && lineHistory.filter { $0 == $0.uppercased() && $0 != $0.lowercased() }.count * 2 > lineHistory.count
            let strong = Self.tempo == .hype || (avgLoud > 0.05 && loud > avgLoud * 1.1)
            if Self.powerHits, Self.isShout(cur, loud: strong, capitals: capitals) { dir.hit = dir.hits % LookScene.hits; dir.hits += 1 } else { dir.hit = nil }
        }
        return dir.hit
    }
    static var punch: CGFloat = 1.15  // how hard hype moves hit; grows with the tempo
    private var sungHype = false  // this line's words snap in as they are sung instead of fading in up front
    private var current: CALayer?
    private var lastZone = -1
    private var lastStyle = -1
    // what the sung-word animations need, kept so they can be re-timed when the clock is corrected mid-line
    private var sungLits: [CALayer] = [], sungWords: [CALayer] = [], sungMasks: [CALayer?] = [], sungMarks: [CALayer?] = []
    private var sungWidths: [CGFloat] = [], sungChars: [Int] = [], sungK: CGFloat = 1, sungPad: CGFloat = 0, sungDelays: [Double] = []

    /// Fill, highlighter and pop for each word, from `delays` (seconds from `at` until each word starts, plus the line's end).
    /// A fill ends when the next word starts, but no later than a plausible length for the word: a word before a long
    /// pause must not crawl across the silence.
    private func applySung(_ delays: [Double], at sungNow: CFTimeInterval, retiming: Bool) {
        guard delays.count == sungWords.count + 1 else { return }
        let lead = 0.1  // start early: display and commit latency make a fill that starts on time look late
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in sungWords.indices {
            let l = sungWords[i]
            sungMasks[i]?.removeAnimation(forKey: "wipe")
            sungLits[i].removeAnimation(forKey: "light")
            sungMarks[i]?.removeAnimation(forKey: "mark")
            l.removeAnimation(forKey: "transform.scale.sung"); l.removeAnimation(forKey: "position.y.sung")
            let cap = max(0.5, 0.45 + 0.13 * Double(sungChars[i]))
            let s0 = delays[i] - lead, e0 = min(max(delays[i + 1] - lead, s0 + 0.12), s0 + cap)
            if sungHype {  // hidden until its moment, then snaps in oversized and springs to rest: no fade
                for key in ["reveal", "snap.transform.scale", "snap.transform.rotation.z", "snap.position.y"] { l.removeAnimation(forKey: key) }
                let at = max(s0, retiming ? 0 : Double(i) * 0.025)
                if at > 0 || !retiming {
                    let hide = CABasicAnimation(keyPath: "opacity")
                    hide.fromValue = 0; hide.toValue = 0; hide.duration = max(at, 0.001); hide.beginTime = sungNow
                    l.add(hide, forKey: "reveal")
                    let tilt: CGFloat = i % 2 == 0 ? 1 : -1
                    for (key, from) in [("transform.scale", 0.24 * Self.punch * sungForce), ("transform.rotation.z", 0.085 * tilt * Self.punch), ("position.y", -26 * sungK)] {
                        let a = CASpringAnimation(keyPath: key)
                        a.fromValue = from; a.toValue = 0; a.isAdditive = true
                        a.mass = 1; a.stiffness = 520; a.damping = 20; a.duration = a.settlingDuration
                        a.beginTime = sungNow + at
                        l.add(a, forKey: "snap." + key)
                    }
                }
            }
            if !Self.sweep {  // the whole word lights up when it starts; the highlighter grows quickly with it
                if s0 + 0.18 > 0 {
                    let a = CABasicAnimation(keyPath: "opacity")
                    a.fromValue = 0; a.toValue = 1; a.duration = 0.18; a.beginTime = sungNow + s0; a.fillMode = .backwards
                    a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    sungLits[i].add(a, forKey: "light")
                }
                if s0 + 0.28 > 0, let hl = sungMarks[i] {
                    let a = CABasicAnimation(keyPath: "transform.scale.x")
                    a.fromValue = 0; a.toValue = 1; a.duration = 0.28; a.beginTime = sungNow + s0; a.fillMode = .backwards
                    a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    hl.add(a, forKey: "mark")
                }
            } else if e0 > 0, let m = sungMasks[i] {
                let a = CABasicAnimation(keyPath: "position.x")
                // the hard edge is at the word's left side at its start time and at its right side at its end time; the mask is padded
                // on the right for the glow, so it travels that much further in proportionally longer
                a.isAdditive = true; a.fromValue = -(sungWidths[i] + sungPad); a.toValue = 0
                a.duration = (e0 - s0) * Double((sungWidths[i] + sungPad) / sungWidths[i]); a.beginTime = sungNow + s0; a.fillMode = .backwards
                a.timingFunction = CAMediaTimingFunction(name: .linear)
                m.add(a, forKey: "wipe")
            }
            if Self.sweep, e0 > 0, let hl = sungMarks[i] {
                let a = CABasicAnimation(keyPath: "transform.scale.x")
                a.fromValue = 0; a.toValue = 1; a.duration = e0 - s0; a.beginTime = sungNow + s0; a.fillMode = .backwards
                a.timingFunction = CAMediaTimingFunction(name: .linear)
                hl.add(a, forKey: "mark")
            }
            if Self.thump && !reduce && s0 > (retiming ? 0.05 : Double(i) * 0.055 + 0.25) {  // small pop as the word starts being sung
                func pulse(_ key: String, _ from: CGFloat) {
                    let p = CASpringAnimation(keyPath: key)
                    p.fromValue = from; p.toValue = 0; p.isAdditive = true
                    p.mass = 1; p.stiffness = 230; p.damping = 11; p.initialVelocity = 0
                    p.duration = p.settlingDuration; p.beginTime = sungNow + s0
                    l.add(p, forKey: key + ".sung")
                }
                pulse("transform.scale", 0.2)
                pulse("position.y", -10 * sungK)
            }
        }
        CATransaction.commit()
        if Self.sweep, CommandLine.arguments.contains("--debug-fill") { probeFill(delays, at: sungNow, lead: lead) }
    }

    /// The clock was corrected mid-line: re-time the running fills without replaying the entrance.
    func retime(_ delays: [Double]) {
        scene.retime(delays)
        if current == nil { resume() }
        guard let g = current, !sungDelays.isEmpty else { return }
        sungDelays = delays
        applySung(delays, at: g.convertTime(CACurrentMediaTime(), from: nil), retiming: true)
    }

    private func probeFill(_ delays: [Double], at sungNow: CFTimeInterval, lead: Double) {
        guard let g = current else { return }
        let wall0 = CACurrentMediaTime() - (g.convertTime(CACurrentMediaTime(), from: nil) - sungNow)
        for i in sungWords.indices where delays[i] - lead > 0.3 {
            let cap = max(0.5, 0.45 + 0.13 * Double(sungChars[i]))
            let s0 = delays[i] - lead, e0 = min(max(delays[i + 1] - lead, s0 + 0.12), s0 + cap)
            let mid = (s0 + e0) / 2
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, wall0 + mid - CACurrentMediaTime())) { [weak self] in
                guard let self, let m = self.sungMasks[i], let pr = m.presentation() else { return }
                let edge = self.sungWidths[i] + self.sungPad + (pr.position.x - m.position.x)  // opaque edge in the word's own coordinates
                let want = min(1, max(0, (CACurrentMediaTime() - wall0 - s0) / (e0 - s0)))  // where the fill should be at this very moment
                FileHandle.standardError.write(String(format: "fill word %d: should be %.2f, is %.2f\n", i, want, edge / self.sungWidths[i]).data(using: .utf8)!)
            }
        }
    }

    enum Tempo { case chill, mid, hype }
    static var tempo = Tempo.mid
    static var automaticTempo = true
    private var bag: [Int] = []  // hype transitions not used yet, so none repeats until all have played
    private var beats = 0
    private var wave: CAShapeLayer?  // one per lyric line: it fades in and out with the line instead of travelling
    private var shown: [CGFloat] = []  // bar heights on screen, so bars fall softly

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        var depth = CATransform3DIdentity
        depth.m34 = -1 / 900  // perspective, for the 3D flip
        layer?.sublayerTransform = depth
        layer?.addSublayer(scene.host)
    }

    /// Add `a` to a throwaway layer and remove the layer once it has played.
    private func burst(_ l: CALayer, _ a: CAAnimation, delay: Double, life: Double) {
        l.opacity = 0  // model state: gone; only the animation shows it
        layer?.addSublayer(l)
        a.beginTime = CACurrentMediaTime() + delay
        l.add(a, forKey: "burst")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + life + 0.2) { l.removeFromSuperlayer() }
    }

    private func grow(_ keys: [(String, Any, Any)], _ duration: Double) -> CAAnimationGroup {
        let g = CAAnimationGroup()
        g.animations = keys.map { let a = CABasicAnimation(keyPath: $0.0); a.fromValue = $0.1; a.toValue = $0.2; return a }
        g.duration = duration
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return g
    }

    /// A small, faint shockwave ring.
    private func ring(at p: CGPoint, color: NSColor, delay: Double) {
        let c = CAShapeLayer(), r = bounds.width * 0.04
        c.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
        c.position = p
        c.path = CGPath(ellipseIn: c.bounds, transform: nil)
        c.fillColor = nil; c.strokeColor = color.cgColor; c.lineWidth = 2
        burst(c, grow([("transform.scale", 0.3, 1.8), ("opacity", 0.45, 0.0)], 0.45), delay: delay, life: 0.45)
    }

    /// A short camera shake of one layer.
    private func shake(_ l: CALayer, strength: CGFloat, delay: Double) {
        for (key, scale) in [("position.x", 1.0), ("position.y", 0.6)] {
            let a = CAKeyframeAnimation(keyPath: key)
            a.isAdditive = true; a.duration = 0.28; a.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) + delay
            a.values = [1, -0.8, 0.55, -0.35, 0.18, 0].map { CGFloat($0) * strength * scale * (Bool.random() ? 1 : -1) }
            l.add(a, forKey: "shake." + key)
        }
    }

    /// Coloured slivers that jump around the line, like a broken video signal.
    private func glitchBars(around p: CGPoint, color: NSColor) {
        for i in 0..<4 {
            let b = CALayer()
            b.bounds = CGRect(x: 0, y: 0, width: CGFloat.random(in: 40...150), height: CGFloat.random(in: 2...5))
            b.position = CGPoint(x: p.x + CGFloat.random(in: -220...220), y: p.y + CGFloat.random(in: -60...60))
            b.backgroundColor = [color, .systemCyan, .systemPink][i % 3].cgColor
            let a = CAKeyframeAnimation(keyPath: "opacity")
            a.calculationMode = .discrete; a.duration = 0.3; a.values = [0.6, 0, 0.4, 0]
            burst(b, a, delay: Double(i % 4) * 0.03, life: 0.3)
        }
    }

    /// Speed lines that whip past with a swoosh.
    private func streaks(at p: CGPoint, color: NSColor, toward side: CGFloat, vertical: Bool) {
        guard let host = layer else { return }
        let k = max(0.8, min(2.0, bounds.width / 1512))
        for i in 0..<3 {
            let t = CAGradientLayer()
            let len = CGFloat.random(in: 90...200) * k, thick = CGFloat.random(in: 1.5...3) * k
            t.colors = [color.withAlphaComponent(0).cgColor, color.withAlphaComponent(0.55).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
            t.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
            t.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
            t.bounds = CGRect(x: 0, y: 0, width: vertical ? thick : len, height: vertical ? len : thick)
            t.cornerRadius = thick / 2
            let off = CGFloat(i - 1) * 38 * k + CGFloat.random(in: -16...16) * k
            let travel = side * (vertical ? bounds.height : bounds.width) * 0.18
            let from = CGPoint(x: p.x + (vertical ? off * 3 : -travel), y: p.y + (vertical ? -travel : off))
            let to = CGPoint(x: p.x + (vertical ? off * 3 : travel), y: p.y + (vertical ? travel : off))
            t.position = to; t.opacity = 0  // model state: gone; only the animation shows it
            host.addSublayer(t)
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = NSValue(point: from); move.toValue = NSValue(point: to)
            let flash = CAKeyframeAnimation(keyPath: "opacity")
            flash.values = [0, 1, 0]
            let both = CAAnimationGroup()
            both.animations = [move, flash]; both.duration = Double.random(in: 0.3...0.45); both.beginTime = CACurrentMediaTime() + Double(i) * 0.018
            both.fillMode = .backwards
            both.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            t.add(both, forKey: "streak")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { t.removeFromSuperlayer() }
        }
    }

    private func fadeOutWave() {
        guard let old = wave else { return }
        wave = nil
        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.tempo == .hype ? 0.18 : Self.tempo == .chill ? 0.9 : 0.35)
        CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
        old.opacity = 0
        CATransaction.commit()
    }

    /// Fade out the previous wave and fade a new one in just under this line's block (above it near the bottom edge).
    private func showWave(under block: CGRect, color: NSColor) {
        fadeOutWave()
        let k = max(0.8, min(2.0, bounds.width / 1512))
        let w = min(max(block.width, 360 * k), bounds.width * 0.5), h = 64 * k
        let x = min(max(block.midX, w / 2 + 20), bounds.width - w / 2 - 20)
        let y = block.minY - h - 8 >= 16 ? block.minY - h / 2 - 8 : block.maxY + h / 2 + 8
        let new = CAShapeLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        new.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        new.position = CGPoint(x: x, y: y)
        new.fillColor = color.withAlphaComponent(0.85).cgColor
        new.shadowColor = NSColor.black.cgColor; new.shadowOpacity = 0.4; new.shadowRadius = 4; new.shadowOffset = .zero
        layer?.insertSublayer(new, at: 0)
        CATransaction.commit()
        let f = CABasicAnimation(keyPath: "opacity")
        f.fromValue = 0; f.toValue = 1; f.duration = Self.tempo == .hype ? 0.25 : Self.tempo == .chill ? 1.1 : 0.5
        new.add(f, forKey: "in")
        wave = new
    }

    /// New spectrum from the player (empty = hide). On a beat the lyric block gives a small kick, harder for fast songs.
    func levels(_ l: [Float], beat: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard !l.isEmpty else { fadeOutWave(); shown = []; return }
        if shown.count != l.count { shown = [CGFloat](repeating: 0, count: l.count) }
        for i in l.indices { shown[i] = max(CGFloat(l[i]), shown[i] * (Self.tempo == .chill ? 0.9 : 0.78)) }
        let mean = Float(shown.reduce(0, +) / CGFloat(max(shown.count, 1)))
        loud = loud * 0.97 + mean * 0.03
        avgLoud = avgLoud == 0 ? loud : avgLoud * 0.999 + loud * 0.001  // about 40 s at 23 fps
        if mean > 0.08 { everLoud = true }
        let sum = shown.reduce(0, +)
        if sum > 0.05 {  // where the energy sits: 0 all bass, 1 all treble
            let centroid = shown.enumerated().reduce(CGFloat(0)) { $0 + CGFloat($1.offset) * $1.element } / (sum * CGFloat(max(shown.count - 1, 1)))
            bright = bright * 0.98 + Float(centroid) * 0.02
        }
        scene.audio(shown)
        let w = wave?.bounds.width ?? 0, h = wave?.bounds.height ?? 0
        // low notes in the middle, mirrored out to both sides
        let bars = Array(shown.reversed()) + shown
        let step = w / CGFloat(bars.count), bw = step * 0.55
        let path = CGMutablePath()
        if (shown.max() ?? 0) > 0.02 {  // silence (or no permission) draws nothing
            for (i, v) in bars.enumerated() {
                let bh = max(bw, v * h)
                path.addRoundedRect(in: CGRect(x: CGFloat(i) * step, y: (h - bh) / 2, width: bw, height: bh), cornerWidth: bw / 2, cornerHeight: bw / 2)
            }
        }
        wave?.path = path
        if beat, Self.tempo != .chill, CACurrentMediaTime() > quietUntil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            beats += 1
            scene.beat(energy: avgLoud > 0.05 ? Double(loud / avgLoud) : 1)
            if Self.tempo == .hype, beats % 4 == 0, let w = wave { ring(at: w.position, color: Self.palette.first ?? .white, delay: 0) }
            if Self.thump, let g = current {
                if Self.tempo == .hype, beats % 2 == 0 { shake(g, strength: 5, delay: 0) }
                let a = CABasicAnimation(keyPath: "transform.scale")
                a.isAdditive = true; a.fromValue = Self.tempo == .hype ? 0.045 : 0.02; a.toValue = 0; a.duration = 0.22
                a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                g.add(a, forKey: "beat")
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func attr(_ s: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight) -> NSAttributedString {
        var f = NSFont.systemFont(ofSize: size, weight: weight)
        if let d = f.fontDescriptor.withDesign(.rounded), let r = NSFont(descriptor: d, size: size) { f = r }
        return NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color])
    }

    /// Space the menu bar and the Dock take on this screen.
    private var safeInsets: NSEdgeInsets {
        guard let s = window?.screen else { return NSEdgeInsets() }
        let v = s.visibleFrame, f = s.frame
        let safe = s.safeAreaInsets
        return NSEdgeInsets(top: max(safe.top, f.maxY - v.maxY), left: max(safe.left, v.minX - f.minX),
                            bottom: max(safe.bottom, v.minY - f.minY), right: max(safe.right, f.maxX - v.maxX))
    }

    /// Use median onset spacing to ignore the pause after a sustained final word.
    static func delivery(_ delays: [Double], tempo: Tempo) -> Tempo {
        guard delays.count >= 4 else { return tempo }
        let intervals = zip(delays, delays.dropFirst()).dropLast().map { $1 - $0 }.filter { $0 > 0.03 && $0.isFinite }.sorted()
        guard intervals.count >= 2 else { return tempo }
        let gap = intervals[intervals.count / 2]
        if gap > 0.56 { return .chill }
        if gap < 0.22 { return .hype }
        return tempo
    }

    private(set) var shownWords: [String] = []  // empty while another screen has the line
    var shownLine: CALayer? { current ?? scene.shownLine }
    var shownLook: Look { current != nil ? .classic : scene.shownLook }
    var slides: Bool { current == nil && scene.slides }
    var hits: Bool { current == nil && scene.hitting }
    var journey: Travel?, quietUntil: CFTimeInterval = 0  // the line is on its way from another screen, see ScreenRelay.swift

    /// `arrive`: the line shows this much later, because a copy of it is still on its way from another screen. `rest`: another screen has this line;
    /// this one keeps the scenery, and its old line leaves in that direction.
    func show(_ cur: String, _ next: String, _ delays: [Double] = [], _ roman: String = "", _ trans: String = "", arrive: Double = 0, lane: CGFloat? = nil, rest: CGVector? = nil, exit: CGVector? = nil) {
        guard let host = layer else { return }
        journey = nil
        shownWords = rest == nil ? lyricTokens(cur).map(\.text) : []
        let born = CACurrentMediaTime()  // `delays` were measured just before this call; build time must not delay the fill
        noteHistory(cur)
        let tempo = Self.automaticTempo ? Self.delivery(delays, tempo: Self.tempo) : Self.tempo
        var look = pickLook(cur, tempo: tempo), hit = powerHit(cur)
        if hit != nil, look.usesVideo, VideoLibrary.shared.url != nil {  // the video plays on; one of its own looks stops dead on a shout
            hit = nil
            if VideoLibrary.shared.nativeSource != nil, Self.backdrop != .card { look = .videoFreeze }
        }
        let accent = (Self.lookChoice == "auto" || Self.lookChoice == "reel" ? director.accent : nil)
            ?? tinted(Self.palette.first ?? Self.accents[Self.title.utf8.count % Self.accents.count])
        let next = roman.isEmpty && trans.isEmpty ? next : ""
        if look != .classic || (hit != nil && rest == nil) {  // a whole-scene look draws this line; the classic layers just leave
            if let old = current {
                current = nil
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.15)
                CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
                old.opacity = 0
                CATransaction.commit()
            }
            fadeOutWave()
            if rest != nil, Self.backdrop == .card, !(look.usesVideo && VideoLibrary.shared.url != nil) { scene.hide(); return }  // an empty card would just float there, but one with a video plays on
            scene.show(look, LookContext(size: bounds.size, insets: safeInsets, scale: window?.backingScaleFactor ?? 2, mode: Self.backdrop,
                                         accent: accent, palette: Self.palette,
                                         reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, history: Array(lineHistory.dropLast()), cover: Self.cover,
                                         speed: tempo == .hype ? Double(min(max(Self.punch, 1.1), 1.3)) : tempo == .chill ? 0.8 : 1.0,
                                         beat: tempo == .hype ? 0.03 : tempo == .chill ? 0.008 : 0.018, calm: Self.calm || tempo == .chill, edit: tempo == .hype, videoBackdrop: Self.lookChoice == "musicVideo", cut: Self.lookChoice == "reel", hit: rest == nil ? hit : nil, arrive: arrive, lane: lane, exit: exit, rest: rest),
                       rest == nil ? cur : "", next, delays, roman: roman, trans: trans, born: born)
            return
        }
        scene.clearLine()
        scene.classicBackdrop(size: bounds.size, mode: Self.backdrop, accent: accent, cover: Self.cover, visible: !cur.isEmpty)
        if let way = rest {
            guard let old = current else { return }
            current = nil
            fadeOutWave()
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.24)
            CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { old.position.x += way.dx * bounds.width * 0.06; old.position.y += way.dy * bounds.height * 0.06 }
            old.opacity = 0
            CATransaction.commit()
            return
        }
        // fast songs cut between lines with a swoosh: the old line flies off one way while the new one rushes in behind it
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var swoosh = -1
        if tempo == .hype && !reduceMotion && !Self.calm {
            if bag.isEmpty { bag = Array(0..<8).shuffled() }
            swoosh = bag.removeLast()
        }
        let shout = Self.isShout(cur)
        if shout && !reduceMotion && !Self.calm { swoosh = 5 }  // slam, whatever the tempo
        if shout && CommandLine.arguments.contains("--debug-lyrics") { FileHandle.standardError.write("shout line\n".data(using: .utf8)!) }
        let side: CGFloat = Bool.random() ? 1 : -1
        if let old = current {  // previous line leaves with a quick fade and shrink
            current = nil
            CATransaction.begin()
            CATransaction.setAnimationDuration(tempo == .hype ? 0.11 : tempo == .chill ? 0.8 : 0.3)
            CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
            old.opacity = 0
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: swoosh >= 0 ? .easeIn : .default))
            switch (reduceMotion ? .mid : tempo, swoosh) {
            case (.hype, 0): old.position.x += side * bounds.width * 0.12; old.transform = CATransform3DMakeScale(1.25, 0.9, 1)  // stretched sideways
            case (.hype, 1): old.position.y += side * bounds.height * 0.09; old.transform = CATransform3DMakeScale(0.92, 1.25, 1)
            case (.hype, 2): old.transform = CATransform3DMakeScale(1.3, 1.3, 1)  // comes toward you
            case (.hype, 3): old.position.x += side * bounds.width * 0.08; old.transform = CATransform3DConcat(CATransform3DMakeScale(0.8, 0.8, 1), CATransform3DMakeRotation(-side * 0.3, 0, 0, 1))
            case (.hype, 4): old.transform = CATransform3DMakeRotation(-side * 1.1, 0, 1, 0)  // flips away
            case (_, 5): old.transform = CATransform3DMakeScale(0.6, 0.6, 1)
            case (.hype, 6): old.position.x += side * 30; old.transform = CATransform3DMakeScale(1.15, 0.1, 1)  // collapses like a bad signal
            case (.hype, 7): old.position.y -= bounds.height * 0.09; old.transform = CATransform3DMakeRotation(side * 0.15, 0, 0, 1)
            case (.hype, _): break
            case (.chill, _): old.position.y += 26  // floats away
            case (.mid, _) where !reduceMotion: old.transform = CATransform3DMakeScale(0.94, 0.94, 1)
            default: break
            }
            CATransaction.commit()
        }
        let toks = lyricTokens(cur)
        let words = toks.map { $0.text }
        guard !words.isEmpty, bounds.width > 100 else { fadeOutWave(); return }

        let k = max(0.8, min(2.0, bounds.width / 1512))
        let n = cur.utf16.reduce(0) { $0 + (isCJKUnit($1) ? 2 : 1) }  // Han and kana glyphs are about twice as wide
        var size: CGFloat = (n <= 18 ? 84 : n <= 32 ? 68 : n <= 48 ? 56 : 46) * k
        if shout { size = max(size, min(size * 2.1, bounds.width * 1.1 / CGFloat(max(4, n)))) }  // as big as fits
        var zi = Int.random(in: 0..<Self.zones.count)
        if zi == lastZone { zi = (zi + 1) % Self.zones.count }
        lastZone = zi
        let z = shout ? Zone(x: 0.5, y: 0.52, align: .center) : Self.zones[zi]
        let maxW = bounds.width * (shout ? 0.78 : z.align == .center ? 0.6 : 0.42)
        let longest = words.indices.max { words[$0].count < words[$1].count }
        let scale = window?.backingScaleFactor ?? 2
        let lineH = ceil(size * 1.18), gap = size * 0.28
        func gapBefore(_ i: Int) -> CGFloat { toks[i].space ? gap : size * 0.04 }  // no spaces between Han/kana characters
        let cjkLine = toks.filter { $0.text.utf16.count == 1 && isCJKUnit($0.text.utf16.first!) }.count * 2 > toks.count

        // 1. measure and flow words into rows
        var attrs: [NSAttributedString] = [], ws: [CGFloat] = [], ascents: [CGFloat] = [], descents: [CGFloat] = []
        for (i, w) in words.enumerated() {
            let hook = !shout && !Self.title.isEmpty && Self.bare(w) == Self.title  // the song's title inside a line: bigger, in colour
            let a = attr(w, hook ? size * 1.3 : size, (cjkLine || i == longest || hook) ? accent : .white, .heavy)
            if shout {
                let rim = NSMutableAttributedString(attributedString: a)
                let all = NSRange(location: 0, length: rim.length)
                rim.addAttributes([.foregroundColor: NSColor.white, .strokeColor: accent.blended(withFraction: 0.45, of: .black) ?? .black, .strokeWidth: -5.0], range: all)
                attrs.append(rim)
            } else { attrs.append(a) }
            ws.append(ceil(a.size().width) + 2)
            var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0  // measured, so bigger and fallback fonts fit
            _ = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(a), &asc, &desc, &lead)
            ascents.append(asc); descents.append(max(desc + lead, a.size().height - asc))  // CJK wraps taller than its line
        }
        var rows: [[Int]] = [[]], rw: [CGFloat] = [0]
        for i in words.indices {
            if !rows[rows.count - 1].isEmpty && rw[rw.count - 1] + gapBefore(i) + ws[i] > maxW { rows.append([]); rw.append(0) }
            rw[rw.count - 1] += (rows[rows.count - 1].isEmpty ? 0 : gapBefore(i)) + ws[i]
            rows[rows.count - 1].append(i)
        }
        let W = max(rw.max() ?? 0, next.isEmpty && roman.isEmpty && trans.isEmpty ? 0 : maxW * 0.8)  // group is as wide as its widest part, so edge clamping is right

        // a row is as tall as its tallest word, and its words share one baseline
        let rowAsc = rows.map { $0.map { ascents[$0] }.max() ?? 0 }, rowDesc = rows.map { $0.map { descents[$0] }.max() ?? 0 }
        let rowH = rows.indices.map { max(lineH, ceil(rowAsc[$0] + rowDesc[$0])) }

        // 2. pick a curve; each word rides it and is rotated to the tangent
        var shape = Shape.allCases.randomElement()!
        if W < size * 4 || shout { shape = .straight }
        let amp = size * CGFloat.random(in: 0.35...0.7)
        let slope: CGFloat = shape == .tiltUp ? 0.16 : -0.16
        let pad: CGFloat
        switch shape {
        case .straight: pad = 0
        case .arcUp, .arcDown: pad = amp * 1.1
        case .wave: pad = amp * 0.7
        case .tiltUp, .tiltDown: pad = abs(slope) * W / 2 + lineH * 0.55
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

        // subtitle heights come from the wrapped text, so a long translation or next line is never cut off
        let romA = roman.isEmpty ? nil : attr(roman, size * 0.35, accent.blended(withFraction: 0.55, of: .white) ?? .white, .semibold)
        let transA = trans.isEmpty ? nil : attr(trans, size * 0.32, NSColor.white.withAlphaComponent(0.86), .medium)
        let nextA = next.isEmpty ? nil : attr(next, size * 0.42, NSColor.white.withAlphaComponent(0.6), .semibold)
        func wrappedHeight(_ a: NSAttributedString?) -> CGFloat {
            guard let a else { return 0 }
            let r = a.boundingRect(with: NSSize(width: W, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
            return ceil(r.height) + size * 0.06
        }
        let nextH = wrappedHeight(nextA), transH = wrappedHeight(transA), romH = wrappedHeight(romA)
        let H = rowH.reduce(0, +) + nextH + transH + romH + 2 * pad

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let g = CALayer()
        g.bounds = CGRect(x: 0, y: 0, width: W, height: H)
        // stay clear of the menu bar and the Dock: the wallpaper window covers the whole screen under them
        let m = 40 * k, ins = safeInsets
        let maxHeight = (bounds.height - ins.top - ins.bottom - 2*m) * 0.86
        let fit = max(0.01, min(1, maxHeight / max(H, 1), (bounds.width - ins.left - ins.right - 2*m) / max(W, 1)))
        g.transform = CATransform3DMakeScale(fit, fit, 1)
        let xLo = W * fit / 2 + ins.left + m, xHi = bounds.width - W * fit / 2 - ins.right - m
        let yLo = H * fit / 2 + ins.bottom + m, yHi = bounds.height - H * fit / 2 - ins.top - m
        g.position = CGPoint(x: min(max(z.x * bounds.width, xLo), max(xLo, xHi)),
                             y: min(max(z.y * bounds.height, yLo), max(yLo, yHi)))
        g.shadowColor = NSColor.black.cgColor; g.shadowOpacity = shout ? 0.9 : 0.55; g.shadowRadius = (shout ? 22 : 10) * k; g.shadowOffset = .zero
        var wordLayers: [CALayer] = []
        var lits: [LyricText] = []
        var marks: [CALayer?] = []
        // the highlighter marks only a few key words: the longest word, or a short run of characters in a Han/kana line
        var marked = Set<Int>()
        if cjkLine {
            let run = min(words.count, max(2, min(4, words.count / 3)))
            let first = Int.random(in: 0...(words.count - run))
            marked = Set(first..<first + run)
        } else if let l = longest { marked = [l] }
        let timed = delays.count == words.count + 1
        let popMode = (tempo == .hype || shout) && !Self.calm && timed && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let glowPad = size * 0.3
        for (r, row) in rows.enumerated() {
            var x: CGFloat = z.align == .left ? 0 : z.align == .right ? W - rw[r] : (W - rw[r]) / 2
            let cyBase = H - pad - rowH[..<r].reduce(0, +) - rowH[r] / 2
            let baseline = (rowH[r] - rowAsc[r] - rowDesc[r]) / 2 + rowDesc[r]
            for i in row {
                let c = CALayer()
                c.bounds = CGRect(x: 0, y: 0, width: ws[i], height: rowH[r])
                let cx = x + ws[i] / 2, w = warp(cx)
                c.position = CGPoint(x: cx, y: cyBase + w.dy)
                if w.angle != 0 { c.transform = CATransform3DMakeRotation(w.angle, 0, 0, 1) }
                let box = CGRect(x: 0, y: baseline - descents[i], width: ws[i], height: ceil(ascents[i] + descents[i]))
                let dim = LyricText(attrs[i], box: box, scale: scale), lit = LyricText(attrs[i], box: box, scale: scale)
                c.addSublayer(dim); c.addSublayer(lit)
                dim.opacity = 0.38  // not yet sung
                var mark: CALayer?
                if timed {
                    if Self.sweep && !popMode {  // the bright copy shows only behind a hard-edged rectangle that moves across the word (padded so the glow is not clipped)
                        let m = CALayer()
                        m.backgroundColor = NSColor.black.cgColor
                        // as tall as the whole text layer; its right edge sweeps, so sideways it stays `glowPad` past the word
                        m.frame = CGRect(x: lit.room - glowPad, y: -glowPad, width: ws[i] + 2 * glowPad, height: lit.bounds.height + 2 * glowPad)
                        lit.mask = m
                    }
                    lit.shadowColor = accent.cgColor; lit.shadowOpacity = 0.9; lit.shadowRadius = glowPad * 0.55; lit.shadowOffset = .zero
                    if marked.contains(i) {  // highlighter stroke under the word, grown left to right as it is sung
                        let hl = CALayer()
                        hl.anchorPoint = CGPoint(x: 0, y: 0.5)
                        hl.bounds = CGRect(x: 0, y: 0, width: ws[i] + 8 * k, height: rowH[r] * 0.6)
                        hl.position = CGPoint(x: -4 * k, y: rowH[r] * 0.47)
                        hl.cornerRadius = hl.bounds.height * 0.32
                        hl.backgroundColor = accent.withAlphaComponent(0.3).cgColor
                        c.insertSublayer(hl, at: 0)
                        mark = hl
                    }
                }
                g.addSublayer(c); wordLayers.append(c); lits.append(lit); marks.append(mark)
                x += ws[i] + (i + 1 < words.count ? gapBefore(i + 1) : 0)
            }
        }
        func subtitle(_ a: NSAttributedString?, y: CGFloat, height: CGFloat) -> LyricText? {
            guard let a else { return nil }
            let t = LyricText(a, box: CGRect(x: 0, y: y, width: W, height: height), align: z.align, scale: scale)
            g.addSublayer(t)
            return t
        }
        let romanLayer = subtitle(romA, y: nextH + transH, height: romH)  // pinyin / romaji of the line
        let transLayer = subtitle(transA, y: nextH, height: transH)  // English meaning of the line
        let nextLayer = subtitle(nextA, y: 0, height: nextH)
        host.addSublayer(g)
        current = g
        if arrive > 0 {
            let wait = CABasicAnimation(keyPath: "opacity")
            wait.fromValue = 0; wait.toValue = 1; wait.duration = 0.12; wait.beginTime = born + arrive; wait.fillMode = .backwards
            g.add(wait, forKey: "arrive")
        }
        CATransaction.commit()
        showWave(under: g.frame, color: accent)

        // 3. entrance. All motion is additive so it stacks on each word's curve rotation and position.
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var style = Int.random(in: 0..<Self.styleCount)
        if style == lastStyle { style = (style + 1) % Self.styleCount }
        lastStyle = style
        let now = g.convertTime(CACurrentMediaTime(), from: nil)
        let sungNow = g.convertTime(born, from: nil)
        let from = CGPoint(x: (Bool.random() ? 1 : -1) * CGFloat.random(in: 280...480) * k,
                           y: (Bool.random() ? 1 : -1) * CGFloat.random(in: 120...300) * k)
        let th0 = CGFloat.random(in: 0..<2 * CGFloat.pi)
        sungWords = wordLayers; sungLits = lits; sungMasks = lits.map { $0.mask }; sungMarks = marks; sungWidths = ws; sungChars = words.map { $0.count }; sungK = k; sungPad = glowPad
        sungDelays = timed ? delays : []
        sungHype = popMode
        sungForce = shout ? 1.9 : 1
        if timed { applySung(delays, at: sungNow, retiming: false) }
        if swoosh >= 0 {
            func rush(_ key: String, _ from: CGFloat) {
                let a = CASpringAnimation(keyPath: key)  // overshoots and snaps back: reads as force, not as a glide
                a.isAdditive = true; a.fromValue = from * 1.4 * Self.punch; a.toValue = 0
                a.mass = 1; a.stiffness = 320; a.damping = 19; a.duration = a.settlingDuration
                g.add(a, forKey: "rush." + key)
            }
            switch swoosh {
            case 0: rush("position.x", -side * bounds.width * 0.12); rush("transform.scale.x", 0.25)
            case 1: rush("position.y", -side * bounds.height * 0.09); rush("transform.scale.y", 0.25)
            case 2: rush("transform.scale", -0.35)
            case 3: rush("position.x", -side * bounds.width * 0.08); rush("transform.rotation.z", side * 0.3); rush("transform.scale", -0.2)
            case 4: rush("transform.rotation.y", side * 1.1); rush("transform.scale", -0.15)
            case 5:  // slam: comes down from larger, lands with one ring
                rush("transform.scale", 0.23)
                ring(at: g.position, color: accent, delay: 0.14)
                if shout { ring(at: g.position, color: .white, delay: 0.24); streaks(at: g.position, color: accent, toward: side, vertical: false) }
                if Self.thump { shake(g, strength: 14, delay: 0.14) }
            case 6:  // a short dissolve with an optional sideways kick
                let o = CAKeyframeAnimation(keyPath: "opacity")
                o.calculationMode = .linear; o.duration = 0.24; o.values = [0, 0.72, 1]
                g.add(o, forKey: "rush.flicker")
                if Self.thump {
                    let j = CAKeyframeAnimation(keyPath: "position.x")
                    j.isAdditive = true; j.calculationMode = .discrete; j.duration = 0.3
                    j.values = [-30, 20, -12, 6, 0].map { CGFloat($0) * side }
                    g.add(j, forKey: "rush.glitch")
                }
                glitchBars(around: g.position, color: accent)
            default:  // drop: falls in from a little above
                rush("position.y", bounds.height * 0.09)
                if Self.thump {
                    let q = CAKeyframeAnimation(keyPath: "transform.scale.y")
                    q.isAdditive = true; q.values = [0.2, 0.14, -0.12, 0.05, 0]; q.duration = 0.45
                    g.add(q, forKey: "rush.squash")
                    shake(g, strength: 9, delay: 0.18)
                }
            }
            if swoosh < 4 { streaks(at: g.position, color: accent, toward: side, vertical: swoosh == 1) }
        }
        for (i, l) in wordLayers.enumerated() {
            let enterS = reduce ? 0 : min(0.28, Double(i) * (tempo == .hype ? 0.018 : 0.042))
            let t0 = now + enterS
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = 1; fade.duration = tempo == .hype ? 0.08 : tempo == .chill ? 0.9 : 0.25; fade.beginTime = t0; fade.fillMode = .backwards
            if !popMode { l.add(fade, forKey: "fade") }
            if reduce || popMode { continue }  // popped-in words are animated in applySung, at the moment they are sung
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
            if Self.calm || tempo == .chill {
                let rise = CABasicAnimation(keyPath: "position.y")
                rise.isAdditive = true; rise.fromValue = -size * (tempo == .hype ? 0.42 : 0.16); rise.toValue = 0
                rise.beginTime = t0; rise.fillMode = .backwards; rise.duration = tempo == .hype ? 0.22 : 0.52
                rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
                l.add(rise, forKey: "softRise")
                continue
            }
            if tempo == .hype {  // hard and short: slam, whip, flip, punch up
                func snap(_ key: String, _ from: CGFloat) {
                    let a = spring(key, from)
                    a.stiffness = 420; a.damping = 21; a.duration = a.settlingDuration
                    l.add(a, forKey: key)
                }
                switch style % 4 {
                case 0: snap("transform.scale", 0.45)
                case 1:
                    let a = CABasicAnimation(keyPath: "position.x")
                    a.isAdditive = true; a.fromValue = 110 * k * (style > 3 ? 1 : -1); a.toValue = 0; a.duration = 0.2; a.beginTime = t0; a.fillMode = .backwards
                    a.timingFunction = CAMediaTimingFunction(controlPoints: 0.05, 0.9, 0.2, 1)
                    l.add(a, forKey: "whip")
                case 2: snap("transform.rotation.z", 0.25 * dir); snap("transform.scale", -0.3)
                default: snap("position.y", -50 * k)
                }
                continue
            }
            if tempo == .chill {  // slow and soft: rise, bloom, sway
                func ease(_ key: String, _ from: CGFloat) {
                    let a = CABasicAnimation(keyPath: key)
                    a.isAdditive = true; a.fromValue = from; a.toValue = 0; a.duration = 1.3; a.beginTime = t0; a.fillMode = .backwards
                    a.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                    l.add(a, forKey: key)
                }
                switch style % 3 {
                case 0: ease("position.y", -28 * k)
                case 1: ease("transform.scale", 0.16)
                default: ease("position.x", 55 * k * (style > 2 ? 1 : -1)); ease("transform.rotation.z", 0.06)
                }
                continue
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
            f.fromValue = 0; f.toValue = 1; f.duration = popMode ? 0.08 : 0.35; f.beginTime = now + (popMode ? 0.12 : 1) * 0.3; f.fillMode = .backwards
            t.add(f, forKey: "fade")
        }
        if let t = transLayer {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 0; f.toValue = 1; f.duration = popMode ? 0.08 : 0.4; f.beginTime = now + (popMode ? 0.12 : 1) * 0.4; f.fillMode = .backwards
            t.add(f, forKey: "fade")
        }
        if let t = nextLayer {
            let f = CABasicAnimation(keyPath: "opacity")
            f.fromValue = 0; f.toValue = 1; f.duration = popMode ? 0.08 : 0.4; f.beginTime = now + (popMode ? 0.12 : 1) * 0.5; f.fillMode = .backwards
            t.add(f, forKey: "fade")
        }
        if !reduce && !Self.calm && tempo == .hype {  // fast songs push in instead of drifting
            let d = CABasicAnimation(keyPath: "transform.scale")
            d.isAdditive = true; d.fromValue = 0; d.toValue = 0.08; d.duration = 4; d.fillMode = .forwards; d.isRemovedOnCompletion = false
            g.add(d, forKey: "push")
        } else if !reduce {  // slow drift for the life of the line
            let d = CABasicAnimation(keyPath: "position.y")
            d.isAdditive = true; d.fromValue = 0; d.toValue = 14 * k; d.duration = 8; d.fillMode = .forwards; d.isRemovedOnCompletion = false
            g.add(d, forKey: "drift")
        }
    }
}

/// Han and kana have no spaces between words.
func isCJKUnit(_ c: unichar) -> Bool { (0x3040...0x30FF).contains(c) || (0x3400...0x9FFF).contains(c) || (0xF900...0xFAFF).contains(c) }

/// Any Hangul, Thai, Cyrillic, Greek, Hebrew, Arabic, Devanagari, Han or kana.
func hasNonLatinScript(_ s: String) -> Bool {
    s.utf16.contains { c in
        isCJKUnit(c) || (0x0370...0x06FF).contains(c) || (0x0900...0x097F).contains(c)
            || (0x0E00...0x0E7F).contains(c) || (0x1100...0x11FF).contains(c) || (0x3130...0x318F).contains(c) || (0xAC00...0xD7AF).contains(c)
    }
}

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
    var onLine: (String, String, [Double], String, String) -> Void = { _, _, _, _, _ in }  // the 4th is the romanization of the current line ("" = none)
    var onPalette: ([NSColor]) -> Void = { _ in }
    var onPlaying: (Bool) -> Void = { _ in }
    var onTitle: (String) -> Void = { _ in }
    var onRate: (Double?) -> Void = { _ in }  // sung syllables per second: a tempo hint when the audio cannot be heard
    var onSong: (String, String, Double, Double) -> Void = { _, _, _, _ in }  // title, artist, length and place in seconds
    /// Off: only the song is followed, for the vinyl room. No lyrics are looked up.
    var wordsWanted = true
    var onRetime: ([Double]) -> Void = { _ in }  // the clock moved a little mid-line: new word times for the line on screen
    var romanize = true
    /// Seconds the lyrics run ahead of the player (negative = behind). Bluetooth audio arrives 0.1 to 0.3s after the player's
    /// position, so the right value depends on the speaker.
    var offset = 0.0
    /// Karaoke mode plays the song this many seconds behind the player, so the lyrics wait for it.
    var lag = 0.0 { didSet { if lag != oldValue { DispatchQueue.main.async { self.redraw() } } } }
    var onVideoTime: (Double) -> Void = { _ in }
    func syncVideo() { onVideoTime(Date().timeIntervalSince(base) - lag) }
    private var clock: Double { Date().timeIntervalSince(base) + offset - lag }
    var translate = true
    var onNeedLanguage: (Locale.Language) -> Void = { _ in }  // a song's language is supported but not downloaded yet
    private var trans: [String] = []  // English meaning of each line, [] = none
    private var ja = false  // song has kana: read Han characters as Japanese, not Mandarin
    struct Track { var lines: [Line]; var words: [[Double]]; var trans: [String] = [] }  // words[i] = song time (s) each word of line i starts, plus one last entry: when the line's last word ends; [] = no timing
    private var lines: [Line] = []
    private var words: [[Double]] = []
    private var cache: [String: Track] = [:]
    private var base = Date(), key = ""
    private var app = "Spotify"
    private var song = ("", ""), seconds = 0.0
    private var fastTicks = 0  // after a track change, re-check the player's position soon, in case the event carried a stale one
    private var fetching = Set<String>()
    private var emitted = -2  // index of the line last shown, so ticks do not replay its animation
    private var timer: Timer?
    private static let names = ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"]

    func start() {
        for n in Lyrics.names {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(changed(_:)), name: Notification.Name(n), object: nil)
        }
    }
    func stop() { DistributedNotificationCenter.default().removeObserver(self); reset() }

    private func reset() { VideoLibrary.shared.select(nil); timer?.invalidate(); timer = nil; lines = []; words = []; key = ""; emitted = -2; ja = false; onLine("", "", [], "", ""); onPalette([]); trans = []; onRate(nil); onPlaying(false) }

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
        onPlaying(true)
        onTitle(name.replacingOccurrences(of: #"\s*[-(\[].*$"#, with: "", options: .regularExpression))
        let k = "\(artist)|\(name)"
        // same track = resume or seek: ask the player where it really is instead of trusting the event
        base = Date().addingTimeInterval(-(k == key ? (Lyrics.position(of: app) ?? pos) : pos))
        seconds = ms / 1000; onSong(name, artist, seconds, Date().timeIntervalSince(base))
        if k == key {
            schedule(force: true)
            guard wordsWanted else { return }
            if lines.isEmpty { loadLyrics(k, name, artist, ms / 1000) }  // an earlier fetch failed or the song just has none: try again
            return
        }
        if wordsWanted { VideoLibrary.shared.select(VideoSong(artist: artist, title: name), seconds: ms / 1000) }
        song = (name, artist); key = k; emitted = -2; fastTicks = 3; timer?.invalidate(); lines = []; words = []; trans = []; onLine("", "", [], "", ""); onPalette([]); onRate(nil)
        if VideoLibrary.shared.url != nil { schedule(force: true) }
        Lyrics.fetchPalette(app: app) { [weak self] p in if self?.key == k { self?.onPalette(p) } }
        guard wordsWanted else { return schedule() }
        if let c = cache[k] { load(c); resync(); schedule(force: true); translateTrack(); return }
        loadLyrics(k, name, artist, ms / 1000)
    }

    /// Fetch lyrics for `k`. Empty results are never cached: a network error or rate limit while skipping through songs
    /// would otherwise leave that song without lyrics until the cache fills up.
    private func loadLyrics(_ k: String, _ name: String, _ artist: String, _ secs: Double) {
        guard fetching.insert(k).inserted else { return }
        Lyrics.fetch(name: name, artist: artist, secs: secs) { [weak self] tr in
            guard let self else { return }
            self.fetching.remove(k)
            if !tr.lines.isEmpty {
                if self.cache.count > 50 { self.cache.removeAll() }
                self.cache[k] = tr
            }
            guard self.key == k else { return }
            self.load(tr); self.resync(); self.schedule(force: true)
            self.translateTrack()
        }
    }

    private func load(_ t: Track) {
        lines = t.lines; words = t.words; trans = t.trans
        ja = t.lines.contains { $0.s.utf16.contains { (0x3040...0x30FF).contains($0) } }
        var syl = 0.0, secs = 0.0
        for (i, l) in t.lines.enumerated().dropLast() where !l.s.isEmpty {
            syl += lyricTokens(l.s).reduce(0) { $0 + Lyrics.syllables($1.text) }
            secs += min(6, t.lines[i + 1].t - l.t)
        }
        onRate(secs > 10 ? syl / secs : nil)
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
        if CommandLine.arguments.contains("--debug-lyrics") {
            FileHandle.standardError.write(String(format: "clock error %+.3fs\n", e - pos).data(using: .utf8)!)
        }
        guard abs(e - pos) > 0.2 else { return false }  // Spotify's position is smooth to a few ms, so a 0.2s error is real
        base = Date().addingTimeInterval(-pos)
        if !key.isEmpty { onSong(song.0, song.1, seconds, pos) }  // paused: a seek is no reason to turn the record
        if abs(e - pos) > 0.7 { return true }  // a jump replays the line
        if emitted >= 0, emitted < lines.count { onRetime(wordDelays(emitted, clock)) }  // a small drift re-times it in place
        return false
    }

    private func schedule(force: Bool = false) {
        timer?.invalidate()
        guard !lines.isEmpty || VideoLibrary.shared.url != nil else {
            if force { onLine("", "", [], "", "") }
            if !key.isEmpty, VinylRoom.shared.always { follow() }  // no lines to wake up for, but the arm has to know about a seek
            return
        }
        let e = clock
        let i = lines.lastIndex { $0.t <= e }
        let next = (i ?? -1) + 1
        if force || (i ?? -1) != emitted {
            emitted = i ?? -1
            var delays: [Double] = []
            var roman = "", meaning = ""
            if let i {
                if translate, i < trans.count, trans[i].lowercased() != lines[i].s.lowercased() { meaning = trans[i] }
                if romanize { roman = Lyrics.romanize(lines[i].s, ja: ja) }
                let ws = lyricTokens(lines[i].s).map { $0.text }
                delays = wordDelays(i, e)
                if CommandLine.arguments.contains("--debug-lyrics") {
                    FileHandle.standardError.write(String(format: "line %d at %.1fs: %d words, real timing: %@, romanization chars: %d\n", i, e, ws.count,
                        (i < words.count && words[i].count == ws.count + 1) ? "true" : "false", roman.count).data(using: .utf8)!)
                }
            }
            onLine(i.map { lines[$0].s } ?? "", next < lines.count ? lines[next].s : "", delays, roman, meaning)
        }
        if VideoLibrary.shared.url != nil { syncVideo() }
        // wake at the next line, but at least every 2.5s (0.7s right after a track change) so a seek or a stale position is
        // noticed quickly. Keep ticking after the last line too: a clock that ran past the end must still be able to recover.
        let cap = fastTicks > 0 ? 0.7 : 2.5
        let wait = next < lines.count ? lines[next].t - e : cap
        let t = Timer(timeInterval: min(max(0.05, wait), cap), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.fastTicks = max(0, self.fastTicks - 1)
            self.schedule(force: self.resync())
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Seconds from `e` (song time now) until each word of line `i` is sung, plus the line's end. Real per-word times when
    /// lrclib has them; otherwise an estimate: the sung part of the line is guessed from its syllable count (about 0.3s each,
    /// never longer than the gap to the next line) and shared out by syllables.
    private func wordDelays(_ i: Int, _ e: Double) -> [Double] {
        let ws = lyricTokens(lines[i].s).map { $0.text }
        if i < words.count, words[i].count == ws.count + 1 { return words[i].map { $0 - e } }
        let gapEnd = i + 1 < lines.count ? lines[i + 1].t : lines[i].t + 6
        let weights = ws.map { Lyrics.syllables($0) }
        let total = max(1, weights.reduce(0, +))
        let dur = min(max(0.3 * total + 0.4, 0.6), max(0.6, (gapEnd - lines[i].t) * 0.92))
        var out: [Double] = [], acc = 0.0
        for w in weights { out.append(lines[i].t + dur * acc / total - e); acc += w }
        out.append(lines[i].t + dur - e)
        return out
    }

    /// Rough syllable count of a word: Hangul blocks, one per Han/kana character, vowel groups in Latin words.
    static func syllables(_ w: String) -> Double {
        var n = 0.0, inVowel = false
        for c in w.lowercased().utf16 {
            if (0xAC00...0xD7AF).contains(c) || isCJKUnit(c) { n += 1; continue }
            let v = Unicode.Scalar(c).map { "aeiouyáàâäéèêëíìîïóòôöúùûüæœ".unicodeScalars.contains($0) } ?? false
            if v && !inVowel { n += 1 }
            inVowel = v
        }
        return max(1, n)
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
            guard hasNonLatinScript(s) else { return "" }  // transliteration also rewrites curly quotes, which is not a reading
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
        if app == "Music" {  // hands the picture over itself
            DispatchQueue.main.async {
                let d = NSAppleScript(source: "tell application \"Music\" to return raw data of artwork 1 of current track")?.executeAndReturnError(nil).data
                guard let d, let p = palette(from: d), let img = NSImage(data: d)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                LyricStage.cover = img; done(p)
            }
            return
        }
        guard app == "Spotify",
              let str = NSAppleScript(source: "tell application \"Spotify\" to return artwork url of current track")?.executeAndReturnError(nil).stringValue,
              let url = URL(string: str), url.scheme == "https", url.host?.hasSuffix("scdn.co") == true else { return }
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 10)) { d, _, _ in
            guard let d, let p = palette(from: d) else { return }
            let img = NSImage(data: d)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            DispatchQueue.main.async { LyricStage.cover = img; done(p) }
        }.resume()
    }

    /// Up to 3 vivid, distinct hues from a 32x32 downsample, pushed bright enough to read on a dark wallpaper.
    /// Grey covers give one near-white colour.
    static func palette(from data: Data) -> [NSColor]? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return palette(of: img)
    }

    static func palette(of img: CGImage) -> [NSColor]? {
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
        let t0 = Date()
        guard let txt = script?.executeAndReturnError(nil).stringValue else { return nil }
        // the player answers mid-call, so the position is as of now minus half the call time
        return Double(txt.replacingOccurrences(of: ",", with: ".")).map { $0 + Date().timeIntervalSince(t0) / 2 }
    }

    func redraw() { schedule(force: true) }
    /// Without lyrics there are no ticks that would notice a seek, so look at the player now and then.
    private func follow() {
        timer?.invalidate()
        timer = .scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.resync() }
        timer?.tolerance = 1
    }
    /// The player to talk to: the one that played last if it is open, else the other. A closed one is never opened.
    private var player: String? {
        func open(_ a: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: a == "Spotify" ? "com.spotify.client" : "com.apple.Music").isEmpty }
        return [app, app == "Spotify" ? "Music" : "Spotify"].first(where: open)
    }
    func playPause() { if let player { NSAppleScript(source: "tell application \"\(player)\" to playpause")?.executeAndReturnError(nil) } }

    /// Moves the playing song. Only a player that is open is asked.
    func seek(_ seconds: Double) {
        guard let player else { return }
        NSAppleScript(source: "tell application \"\(player)\" to set player position to \(Int(max(0, seconds)))")?.executeAndReturnError(nil)
        resync(); schedule(force: true)
    }
    func skip(_ by: Double) { if let player, let p = Lyrics.position(of: player) { seek(p + by) } }

    /// Translate the whole song to English once, on this Mac (Apple's Translation framework: no network, nothing leaves the
    /// machine). Needs the song's language installed under System Settings > General > Language & Region > Translation Languages.
    func translateTrack() {
        guard translate, trans.isEmpty, !lines.isEmpty, #available(macOS 26.0, *) else { return }
        let k = key, snapshot = lines
        Task { @MainActor in
            let debug = CommandLine.arguments.contains("--debug-lyrics")
            func log(_ m: String) { if debug { FileHandle.standardError.write((m + "\n").data(using: .utf8)!) } }
            // language per line (songs often mix, e.g. Korean and English); short ambiguous lines fall back to the song's language
            let whole = NLLanguageRecognizer()
            whole.processString(snapshot.map { $0.s }.joined(separator: "\n"))
            // Latin-script lines are only ever the song's own language (short English lines are often misdetected as something
            // else), and only when most of the song is Latin script; other scripts are detected per line.
            let scripted = snapshot.map { hasNonLatinScript($0.s) }
            let mostlyLatin = scripted.filter { $0 }.count * 10 < snapshot.count * 3
            var groups: [NLLanguage: [(Int, String)]] = [:]
            for (i, l) in snapshot.enumerated() {
                let text = l.s.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                let lang: NLLanguage?
                if scripted[i] {
                    let r = NLLanguageRecognizer()
                    r.processString(text)
                    lang = r.dominantLanguage
                } else { lang = mostlyLatin ? whole.dominantLanguage : nil }
                if let lang, lang != .english { groups[lang, default: []].append((i, text)) }
            }
            var t = [String](repeating: "", count: snapshot.count)
            let en = Locale.Language(identifier: "en")
            for (lang, items) in groups {
                let src = Locale.Language(identifier: lang.rawValue)
                let status = await LanguageAvailability().status(from: src, to: en)
                if status == .supported { self.onNeedLanguage(src); log("translation: \(lang.rawValue) needs a download"); continue }
                guard status == .installed else { log("translation: \(lang.rawValue) unsupported"); continue }
                let reqs = items.map { TranslationSession.Request(sourceText: $0.1, clientIdentifier: String($0.0)) }
                let out: [TranslationSession.Response]
                do { out = try await TranslationSession(installedSource: src, target: en).translations(from: reqs) }
                catch { log("translation: \(lang.rawValue) (\(status)) failed: \(error)"); continue }
                for r in out { if let i = r.clientIdentifier.flatMap({ Int($0) }), i < t.count { t[i] = r.targetText } }
                log("translation: \(out.count) lines from \(lang.rawValue)")
            }
            guard t.contains(where: { !$0.isEmpty }) else { return }
            self.cache[k]?.trans = t
            if self.key == k { self.trans = t; self.schedule(force: true) }
        }
    }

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

/// Hosts the system's language download prompt (only SwiftUI's translationTask can show it).
@available(macOS 15.0, *)
struct TranslationPrep: View {
    let source: Locale.Language
    let done: () -> Void
    @State private var config: TranslationSession.Configuration?
    var body: some View {
        Text("Downloading the translation language…").padding(28)
            .translationTask(config) { session in
                try? await session.prepareTranslation()
                done()
            }
            .onAppear { config = .init(source: source, target: Locale.Language(identifier: "en")) }
    }
}

final class App: NSObject, NSApplicationDelegate {
    let d = UserDefaults.standard
    var windows: [WallpaperWindow] = []
    var current: Item?
    lazy var panel = SettingsWindow(self)
    let lyrics = Lyrics()
    let relay = ScreenRelay()
    let lockOverlay = LockOverlay()
    var locked = false { didSet {
        guard locked != oldValue else { return }
        if locked && flag("lockLyrics", true) { lockOverlay.show() } else { lockOverlay.hide() }
    } }
    var asleep = false
    var powerSrc: CFRunLoopSource?

    var tap: AnyObject?, playerPlaying = false, bpm: Double?, rate: Double?, frame = 0
    var coverTimer: Timer?
    var needed: [String: Locale.Language] = [:]  // translation languages to download, by identifier
    var prepWindow: NSWindow?
    func flag(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { StorageCenter.shared.holdsQuit { sender.reply(toApplicationShouldTerminate: true) } } ? .terminateLater : .terminateNow
    }
    func applicationWillTerminate(_ n: Notification) { VideoLibrary.shared.select(nil); MainActor.assumeIsolated { Workshop.shared.stop() } }

    func applicationDidFinishLaunching(_ n: Notification) {
        TemporaryMovie().clear()
        if !UserDefaults.standard.bool(forKey: "videoLooks2") {  // once: whoever keeps videos out of Auto keeps the newer video looks out too
            UserDefaults.standard.set(true, forKey: "videoLooks2")
            if let off = UserDefaults.standard.stringArray(forKey: "autoOff") { UserDefaults.standard.set(Look.keepingVideosOff(off), forKey: "autoOff") }
        }
        SideList.save(SettingsPage.sections, .driftlight)
        panel.install(); panel.listen()
        if !Self.startedAtLogin { panel.show() }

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
        dnc.addObserver(forName: Notification.Name("dev.driftlight.select"), object: nil, queue: .main) { [weak self] n in  // Halo's moods
            if let it = Library.items().first(where: { $0.dir.lastPathComponent == n.object as? String }) { self?.select(it) }
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.checkCovered() }
        }
        nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.screensChanged() }
        powerSrc = IOPSNotificationCreateRunLoopSource({ ctx in
            let me = Unmanaged<App>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { me.refresh() }
        }, Unmanaged.passUnretained(self).toOpaque()).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), powerSrc, .defaultMode)

        lyrics.romanize = flag("roman", true)
        lyrics.onPalette = { LyricStage.palette = $0; if $0.isEmpty { LyricStage.cover = nil } else { VinylRoom.shared.put(LyricStage.cover) } }
        lyrics.onSong = { VinylRoom.shared.play($0, $1, seconds: $2, at: $3) }
        startRoom()
        lyrics.onTitle = { LyricStage.title = LyricStage.bare($0) }
        lyrics.onRate = { [weak self] r in self?.rate = r; self?.bpm = nil; self?.updateTempo() }
        lyrics.onPlaying = { [weak self] p in self?.playerPlaying = p; self?.updateTap(); if !p { VinylRoom.shared.pause() } }
        lyrics.translate = flag("translate", true)
        lyrics.offset = d.double(forKey: "lyricOffset")
        updateTempo()
        LyricStage.sweep = flag("sweep", true)
        LyricStage.thump = flag("thump", false)
        LyricStage.powerHits = flag("powerHits", true)
        LyricStage.lookChoice = d.string(forKey: "look") ?? "auto"
        LyricStage.syncScreens = flag("lookSync", true)
        LookScene.pulseOn = flag("lookBeat", false)
        LyricStage.calm = flag("lookCalm", true)
        LyricStage.backdrop = Backdrop(rawValue: d.string(forKey: "backdrop") ?? "") ?? .takeover
        VideoLibrary.shared.onMatch = { [weak self] in self?.reloadVideos() }
        lyrics.onVideoTime = { [weak self] seconds in
            self?.windows.forEach { $0.stage.scene.syncVideo(seconds, offset: VideoLibrary.shared.offset) }
        }
        lyrics.onRetime = { [weak self] d in self?.windows.forEach { $0.retime(d) }; self?.relay.retimed() }
        lyrics.onNeedLanguage = { [weak self] l in self?.needed[l.minimalIdentifier] = l }
        lyrics.onLine = { [weak self] c, nx, d, r, tr in
            guard let self else { return }
            let all = self.flag("lyricsAll", true)
            let open = self.windows.filter { !$0.covered && (all || $0.home == NSScreen.screens.first) }
            let turns = open.filter { !$0.stage.scene.fillsWithPlayer }  // YouTube's own full screen player leaves no room for lyrics there
            if !c.isEmpty, self.isOn("lyricsJump"), ScreenRelay.connected(turns.map(\.home.frame)) {
                open.forEach { w in if !turns.contains(w) { w.setLyric(c, nx, d, r, tr) } }
                self.relay.show(c, nx, d, r, tr, on: turns.map { .init(id: $0.home.displayID ?? 0, frame: $0.home.frame, stage: $0.stage) })
            } else { open.forEach { $0.setLyric(c, nx, d, r, tr) } }
            self.lockOverlay.setLyric(c, nx)
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("dev.driftlight.line"), object: c, userInfo: nil, deliverImmediately: true)  // Halo's notch
        }
        listen()

        if CommandLine.arguments.contains("--test-translate"), #available(macOS 26.0, *) {  // which languages can this app translate right now?
            Task { @MainActor in
                let en = Locale.Language(identifier: "en")
                for code in ["ko", "zh-Hans", "zh-Hant", "ja", "es", "fr", "ru", "th", "ar", "de", "pt", "it"] {
                    let src = Locale.Language(identifier: code)
                    let st = await LanguageAvailability().status(from: src, to: en)
                    var note = ""
                    if st == .installed {
                        let r = try? await TranslationSession(installedSource: src, target: en).translations(from: [.init(sourceText: "1")])
                        note = r == nil ? "session failed" : "session ok"
                    }
                    print(code, st, note); fflush(stdout)
                }
            }
        }
        if CommandLine.arguments.contains("--test-tempo") {  // click tracks at known tempos through the analyser
            for want in [80.0, 100.0, 128.0, 150.0] {
                let a = Analyzer(rate: 48000)
                let every = Int(48000 * 60 / want)
                var noise = SystemRandomNumberGenerator()
                let samples = (0..<48000 * 14).map { i -> Float in i % every < 1200 ? Float.random(in: -0.8...0.8, using: &noise) : 0 }
                for c in stride(from: 0, to: samples.count, by: 512) { a.feed(Array(samples[c..<min(c + 512, samples.count)])) { _, _ in } }
                print(String(format: "clicks at %.0f BPM, measured %.1f", want, a.bpm ?? 0))
            }
            fflush(stdout); exit(0)
        }
        if CommandLine.arguments.contains("--test-lock") {  // show the lock overlay now, to check the SkyLight path without locking
            lockOverlay.setLyric("lock screen overlay test", "second line")
            lockOverlay.show()
            print("lock overlay delegated:", !lockOverlay.failed); fflush(stdout)
        }
        let all = Library.items()
        let saved = d.string(forKey: "current")
        current = all.first { $0.dir.lastPathComponent == saved } ?? all.first
        rebuild()
        watchCovered()
        NotchApp.sync()
        ToolsApp.watch()
        MainActor.assumeIsolated { StorageCenter.shared.start() }
        if let c = current, flag("lockStill", true), isOn("wallpaper") { setLockStill(c) }  // was only done on menu pick, so a fresh launch never set it
    }

    /// macOS sends "screen parameters changed" for far more than a new display: an HDR video in our own YouTube
    /// player ramps the brightness headroom and sends over 200 of them in two seconds (HDR in other apps sends us none). Rebuilding for each one left the desktop black, so only a new layout rebuilds.
    func screensChanged() {
        let screens = NSScreen.screens
        guard screens.count != windows.count || zip(screens, windows).contains(where: { $0.frame != $1.frame || $0.displayID != $1.home.displayID }) else {
            for (s, w) in zip(screens, windows) { w.home = s }
            return
        }
        rebuild()
    }

    func rebuild() {
        windows.forEach { $0.retire() }
        windows = isOn("wallpaper") || isOn("lyrics") || isOn("vinylRoom") ? NSScreen.screens.map(WallpaperWindow.init) : []
        windows.forEach { $0.setRoom(isOn("vinylRoom"), touch: isOn("vinylTouch")) }
        if !isOn("wallpaper") { windows.forEach { $0.clear() } } else if let c = current { windows.forEach { $0.show(c) } }
        checkCovered()
        refresh()
        if flag("lyrics", true) { lyrics.redraw() }  // the new screens' stages start empty
    }

    func onBattery() -> Bool {
        let s = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return (IOPSGetProvidingPowerSourceType(s)?.takeRetainedValue() as String?) == "Battery Power"
    }

    /// The one place that decides play vs pause. Paused = decoder idle, ~0 CPU.
    func refresh() {
        let ok = !locked && !asleep && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && !(flag("pauseOnBattery", false) && onBattery())
        windows.forEach {
            $0.setPlaying(ok && !$0.covered && $0.room == nil)
            $0.stage.scene.videoEnabled = ok && !$0.covered
        }  // no occlusion gating: Space switches flip it and caused random pauses
        VinylRoom.shared.awake = !locked && !asleep
        VinylRoom.shared.still = !ok || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        updateTap()
    }

    /// No notification says "a window was maximized" without Accessibility access, so look once a second while the setting is on.
    func watchCovered() {
        coverTimer?.invalidate(); coverTimer = nil
        if flag("pauseCovered", false) {
            coverTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkCovered() }
            coverTimer?.tolerance = 0.3
        }
        checkCovered()
    }

    /// Covered = one ordinary window of another app fills the screen's usable area (maximized or full screen).
    /// Window bounds need no permission; window titles would, so they are not read.
    func checkCovered() {
        var apps: [CGRect] = []
        if flag("pauseCovered", false),
           let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            apps = list.compactMap { w in
                guard w[kCGWindowLayer as String] as? Int == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                      w[kCGWindowOwnerPID as String] as? pid_t != getpid(), let b = w[kCGWindowBounds as String] else { return nil }
                return CGRect(dictionaryRepresentation: b as! CFDictionary)
            }
        }
        let top = NSScreen.screens.first?.frame.maxY ?? 0  // window bounds are measured from the primary screen's top left
        var changed = false, uncovered = false
        for w in windows {
            let f = w.home.frame, v = w.home.visibleFrame, notch = w.home.safeAreaInsets.top
            let usable = CGRect(x: v.minX, y: top - v.maxY, width: v.width, height: v.height)
            let belowNotch = CGRect(x: f.minX, y: top - f.maxY + notch, width: f.width, height: f.height - notch)
            // 12 pt of slack: macOS window tiling leaves a small margin around a "filled" window
            let now = apps.contains { $0.contains(usable.insetBy(dx: 12, dy: 12)) || $0.contains(belowNotch.insetBy(dx: 12, dy: 12)) }
            guard now != w.covered else { continue }
            w.covered = now; changed = true
            if now { w.setLyric("", ""); w.stage.scene.hide(); w.stage.levels([], beat: false) } else { uncovered = true }
            if CommandLine.arguments.contains("--debug-covered") { FileHandle.standardError.write("covered: \(now)\n".data(using: .utf8)!) }
        }
        guard changed else { return }
        refresh()
        if uncovered || isOn("lyricsJump") { lyrics.redraw() }  // the covered screen may have had the line: another one takes it
    }

    /// Listen to the player only while it plays, the wallpaper is visible and the wave is switched on.
    func updateTap() {
        guard #available(macOS 14.2, *) else { return }
        // karaoke is sound, not wallpaper: it keeps going when the screen is covered, locked or saving power
        let karaoke = flag("karaoke", false) && playerPlaying && !asleep
        let wave = flag("wave", true) && isOn("lyrics") && windows.contains { !$0.covered } && !locked && !asleep && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && !(flag("pauseOnBattery", false) && onBattery())
        if !karaoke && !(playerPlaying && wave) {
            (tap as? AudioTap)?.stop()
            lyrics.lag = 0
            windows.forEach { $0.stage.levels([], beat: false) }
            return
        }
        let t = (tap as? AudioTap) ?? AudioTap()
        tap = t
        if !wave { windows.forEach { $0.stage.levels([], beat: false) } }
        let strong = flag("karaokeStrong", true)
        if t.running && t.karaoke == karaoke && (!karaoke || t.strong == strong) { return }
        t.stop()
        t.karaoke = karaoke
        t.strong = strong
        t.onOutputChange = { [weak self, weak t] in
            guard let t, t.running, t.karaoke else { return }
            t.stop(); self?.updateTap()
        }
        t.onFrame = { [weak self] levels, beat, bpm in
            guard let self else { return }
            if let bpm, abs(bpm - (self.bpm ?? 0)) > 1 { self.bpm = bpm; self.updateTempo() }
            self.frame += 1
            guard self.flag("wave", true), beat || self.frame % 2 == 0 else { return }  // about 23 redraws a second is plenty, and half the work
            self.windows.forEach { if !$0.covered { $0.stage.levels(levels, beat: beat) } }
        }
        let ok = t.start()
        lyrics.lag = t.delay
        if CommandLine.arguments.contains("--debug-lyrics") { FileHandle.standardError.write("audio tap started: \(ok)\n".data(using: .utf8)!) }
    }

    /// Animation style: the menu's choice, else the measured tempo, else how densely the lyrics are sung.
    func updateTempo() {
        // densely sung but "slow" audio is usually a fast song heard at half time
        let beat = bpm.map { $0 < 100 && (rate ?? 0) >= 2.7 ? $0 * 2 : $0 }
        let new: LyricStage.Tempo
        LyricStage.automaticTempo = (d.string(forKey: "style") ?? "auto") == "auto"
        switch d.string(forKey: "style") {
        case "chill": new = .chill
        case "mid": new = .mid
        case "hype": new = .hype
        default:
            if let b = beat { new = b >= 115 ? .hype : b <= 95 ? .chill : .mid }
            else if let r = rate { new = r >= 3.2 ? .hype : r <= 1.9 ? .chill : .mid }
            else { new = .mid }
        }
        if new != LyricStage.tempo, CommandLine.arguments.contains("--debug-lyrics") {
            FileHandle.standardError.write("tempo style: \(new) (bpm \(bpm ?? 0), syllables/s \(rate ?? 0))\n".data(using: .utf8)!)
        }
        LyricStage.tempo = new
        LyricStage.punch = CGFloat(min(1.45, max(1, 1 + ((beat ?? 130) - 115) / 90)))
    }

    func select(_ it: Item) {
        current = it; d.set(it.dir.lastPathComponent, forKey: "current")
        if isOn("wallpaper") { windows.forEach { $0.show(it) } }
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

    /// Opened again from Spotlight, Finder or the Launchpad: there is no Dock or menu bar icon to click.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { panel.show(); return false }

    /// A start at login stays silent. The launch event says so; a Mac that just booted counts too, in case the event does not.
    static var startedAtLogin: Bool {
        NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
            || CommandLine.arguments.contains("--at-login") || ProcessInfo.processInfo.systemUptime < 120
    }

    // MARK: settings (called by the window)

    static let startsOff: Set = ["vinylRoom", "pauseOnBattery", "thump", "pauseCovered", "karaoke", "lookBeat"]
    func isOn(_ k: String) -> Bool { flag(k, !Self.startsOff.contains(k)) }

    func set(_ k: String, _ on: Bool) {
        guard on != isOn(k) else { return }
        d.set(on, forKey: k)
        // karaoke learns from the lyrics side whether the player is playing, so the two go together
        if k == "karaoke", on, !isOn("lyrics") { set("lyrics", true) }
        if k == "lyrics", !on { d.set(false, forKey: "karaoke") }
        switch k {
        case "lyrics":
            listen()
            if !isOn("wallpaper") && !isOn("vinylRoom") { rebuild() }  // then the lyrics are the only reason for a window
        case "vinylRoom":
            VinylRoom.shared.always = on
            listen(); rebuild()
        case "vinylTouch": windows.forEach { $0.setRoom(isOn("vinylRoom"), touch: on) }
        case "wallpaper":
            rebuild()
            if on, isOn("lockStill"), let c = current { setLockStill(c) }
        case "roman": lyrics.romanize = on; lyrics.redraw()
        case "thump": LyricStage.thump = on
        case "powerHits": LyricStage.powerHits = on; lyrics.redraw()
        case "lookBeat": LookScene.pulseOn = on
        case "lookCalm": LyricStage.calm = on; lyrics.redraw()
        case "lookSync": LyricStage.syncScreens = on; lyrics.redraw()
        case "lyricsJump": lyrics.redraw()
        case "lyricsAll": windows.forEach { $0.setLyric("", ""); $0.stage.scene.hide() }; lyrics.redraw()
        case "sweep": LyricStage.sweep = on; lyrics.redraw()
        case "translate": lyrics.translate = on; lyrics.translateTrack(); lyrics.redraw()
        case "lockStill": if on, let c = current { setLockStill(c) }
        case "pauseCovered": watchCovered()
        default: break
        }
        refresh()
    }
    /// Follows the player for the lyrics, or for the record in the vinyl room.
    private func listen() {
        lyrics.stop()
        lyrics.wordsWanted = isOn("lyrics")
        if isOn("lyrics") || isOn("vinylRoom") { lyrics.start(); lyrics.syncNow() }
    }
    func startRoom() {
        let room = VinylRoom.shared
        room.always = isOn("vinylRoom"); room.framing = RoomFraming(rawValue: d.string(forKey: "vinylFraming") ?? "") ?? .wide
        room.onSeek = { [weak self] in VinylRoom.shared.moved(to: $0); self?.lyrics.seek($0) }
        room.onToggle = { [weak self] in self?.lyrics.playPause() }
        room.onLamp = { [weak self] in self?.setVinylLight(VinylRoom.shared.night ? "day" : "night") }
        lightRoom()
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in self?.lightRoom() }
    }
    var vinylLight: String { d.string(forKey: "vinylLight") ?? "auto" }  // auto: with the Mac's light and dark mode
    func setVinylLight(_ v: String) { d.set(v, forKey: "vinylLight"); lightRoom(); panel.model?.changed() }
    private func lightRoom() {
        let night = vinylLight == "night" || vinylLight == "auto" && UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        guard night != VinylRoom.shared.night else { return }
        VinylRoom.shared.night = night
        lyrics.redraw()  // the words on the wall change with the light
    }
    func setVinylFraming(_ f: RoomFraming) { d.set(f.rawValue, forKey: "vinylFraming"); VinylRoom.shared.framing = f; windows.forEach { $0.room?.placePads() }; lyrics.redraw() }
    func setStyle(_ id: String) {
        d.set(id, forKey: "style")
        updateTempo()
        lyrics.redraw()
    }
    var autoOff: Set<String> { Set(d.stringArray(forKey: "autoOff") ?? []) }
    func setAuto(_ look: Look, _ on: Bool) {
        var off = autoOff
        if on { off.remove(look.rawValue) } else { off.insert(look.rawValue) }
        d.set(Array(off), forKey: "autoOff")
        resetRotation()
        if look.usesVideo { rescanVideos() }
    }
    func resetRotation() {
        LyricStage.sharedDirector.song = ""
        LyricStage.sharedDirector.left = 0
        LyricStage.sharedDirector.bag = []
        for w in windows { w.stage.resetLocalRotation() }
    }
    func setAutoAll(_ all: Bool) {
        resetRotation()
        d.set(all ? [] : Look.allCases.map { $0.rawValue }, forKey: "autoOff")
        rescanVideos()
    }
    func setLook(_ id: String) {
        d.set(id, forKey: "look")
        LyricStage.lookChoice = id
        if VideoLibrary.shared.url == nil { VideoLibrary.shared.select(VideoLibrary.shared.song) }
        if (id == "musicVideo" || Look(rawValue: id)?.usesVideo == true) { set("lyrics", true) }
        lyrics.redraw()
    }
    func setBackdrop(_ b: Backdrop) {
        d.set(b.rawValue, forKey: "backdrop")
        LyricStage.backdrop = b
        lyrics.redraw()
    }
    func setOffset(_ v: Double) {
        d.set(v, forKey: "lyricOffset")
        lyrics.offset = v
        lyrics.redraw()
    }
    /// Asked for with the control pad or a knock.
    func pad(_ what: String) {
        switch what {
        case "nextLook":
            if ["auto", "musicVideo", "reel"].contains(LyricStage.lookChoice) { windows.forEach { $0.stage.skipLook() }; lyrics.redraw(); break }
            let all = Look.allCases.filter { !$0.usesVideo && !autoOff.contains($0.rawValue) }
            if let i = all.firstIndex(where: { $0.rawValue == LyricStage.lookChoice }) { setLook(all[(i + 1) % all.count].rawValue) } else if let f = all.first { setLook(f.rawValue) }
        case "lyrics", "karaoke": set(what, !isOn(what))
        case "vinyl": set("vinylRoom", !isOn("vinylRoom"))
        case "lyricsEarlier", "lyricsLater": setOffset(min(0.5, max(-0.3, ((lyrics.offset + (what == "lyricsEarlier" ? 0.1 : -0.1)) * 10).rounded() / 10)))
        case "nextWallpaper":
            let all = Library.items(), i = all.firstIndex { $0.dir == current?.dir } ?? -1
            if !all.isEmpty { select(all[(i + 1) % all.count]) }
        case "later in song", "earlier in song": lyrics.skip(what.hasPrefix("later") ? 5 : -5)
        default: break
        }
        panel.model?.changed()
    }
    func downloadLanguage(_ id: String) {
        guard #available(macOS 15.0, *), let lang = needed[id] else { return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 110), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Driftlight translation"
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: TranslationPrep(source: lang) { [weak self, weak w] in
            DispatchQueue.main.async { w?.close(); self?.prepWindow = nil; self?.needed[id] = nil; self?.lyrics.translateTrack() }
        })
        w.center(); prepWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
    var startsAtLogin: Bool { LoginItem.isOn }
    func setLogin(_ on: Bool) {
        do { try LoginItem.set(on) }
        catch { let a = NSAlert(error: error); a.runModal() }
    }
    /// Out of the library, into the Trash, so a mistake can be undone in Finder.
    func trash(_ it: Item) {
        guard (try? FileManager.default.trashItem(at: it.dir, resultingItemURL: nil)) != nil, it.dir == current?.dir else { return }
        if let other = Library.items().first { select(other) } else { current = nil; rebuild() }
    }
    func openLib() { NSWorkspace.shared.open(Library.root) }
    func importWE() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = "Pick the Wallpaper Engine workshop folder (…/workshop/content/431960) or one wallpaper folder"
        guard p.runModal() == .OK, let u = p.url else { return }
        let r = Library.importWE(from: u)
        let a = NSAlert()
        a.messageText = "Imported \(r.copied), skipped \(r.skipped)"
        a.informativeText = "Only video and web wallpapers work. Scene and application types are skipped."
        a.runModal()
        if current == nil { current = Library.items().first; rebuild() }
    }
}

// MARK: - entry

let args = CommandLine.arguments
if args.contains("--test-video") { exit(testMusicVideos(args.count > 2 ? args[2] : nil) ? 0 : 1) }
if args.contains("--test-workshop") {
    Task.detached { exit(await testWorkshop(online: args.contains("--online")) ? 0 : 1) }
    RunLoop.main.run()
}
if args.contains("--test-storage") {
    Task.detached { exit(await testStorage(scan: args.contains("--scan")) ? 0 : 1) }
    RunLoop.main.run()
}
if args.contains("--test-screens") { exit(testScreens() ? 0 : 1) }
if args.contains("--bench-screens") { exit(benchScreens(args) ? 0 : 1) }
if args.count > 2, args[1] == "--film-screens" { exit(filmScreens(args) ? 0 : 1) }
if args.count > 2, args[1] == "--demo-screens" { demoScreens(args) }
if args.contains("--test-scenes") { exit(testScenes() ? 0 : 1) }
if args.count > 1, args[1] == "--photo-looks" { exit(photoLooks(args) ? 0 : 1) }
if args.contains("--test-glyphs") { exit(testGlyphs() ? 0 : 1) }
if let i = args.firstIndex(of: "--login") {  // --login [on|off]: change or show "Open at login", run from inside the app bundle
    do { if args.count > i + 1 { try LoginItem.set(args[i + 1] == "on") } } catch { print("failed: \(error)"); exit(1) }
    print("open at login:", LoginItem.isOn ? "on" : "off"); exit(0)
}
if args.contains("--test-rhyme") { exit(testRhyme() ? 0 : 1) }
if args.count > 2, args[1] == "--photo-pad" { exit(MainActor.assumeIsolated { photoPad(URL(fileURLWithPath: args[2])) } ? 0 : 1) }
if args.contains("--test-pad") { exit(testPad() ? 0 : 1) }
if args.contains("--test-vinyl") { exit(testVinyl() ? 0 : 1) }
if args.count > 2, args[1] == "--test-room" { testRoom(URL(fileURLWithPath: args[2])) }
if args.count > 2, args[1] == "--live-room" { liveRoom(args) }
if args.count > 2, args[1] == "--photo-vinyl" { exit(photoVinyl(args) ? 0 : 1) }
if args.contains("--test-knock") { exit(testKnock() ? 0 : 1) }
if let i = args.firstIndex(of: "--test-video-search"), args.count > i + 2 {  // --test-video-search <artist> <title> [seconds]: the real yt-dlp search
    let song = VideoSong(artist: args[i + 1], title: args[i + 2])
    let seconds = args.count > i + 3 ? Double(args[i + 3]) ?? 0 : 0
    Task {
        let found = await VideoDiscovery.youtubeSearch(song, duration: seconds)
        print("video search:", found?.absoluteString ?? "no match")
        exit(found == nil ? 1 : 0)
    }
    RunLoop.main.run()
}
if args.count > 3, args[1] == "--part" {  // --part notch|glow|widgets|stats on|off: the switches of the Notch page, run from inside the app bundle
    guard NotchApp.url != nil, NotchApp.parts.contains(args[2]) else { print("unknown part, or no notch in this build"); exit(1) }
    NotchApp.set(args[2], args[3] == "on")
    RunLoop.main.run(until: Date().addingTimeInterval(3))
    print(NotchApp.parts.map { "\($0) \(NotchApp.isOn($0) ? "on" : "off")" }.joined(separator: ", ")); exit(0)
}
if args.count > 1, args[1] == "--tools" {  // --tools [settings]: what the packed tools are doing, run from inside the app bundle
    if args.count > 2 { ToolsApp.tell(args[2]); RunLoop.main.run(until: Date().addingTimeInterval(1)) }
    print("tools:", ToolsApp.state); exit(0)
}
if args.count > 2, args[1] == "--test-switches" { testSwitches(URL(fileURLWithPath: args[2])) }
if args.contains("--test-karaoke") { exit(testKaraoke() ? 0 : 1) }
if args.count > 2, args[1] == "--test-window" { testSettingsWindow(URL(fileURLWithPath: args[2])) }
if args.count > 1, args[1] == "--demo-looks" { runLookDemo(args) }
if args.count > 2, args[1] == "--import" {
    let r = Library.importWE(from: URL(fileURLWithPath: args[2]))
    print("imported \(r.copied), skipped \(r.skipped)")
    exit(0)
}
let app = NSApplication.shared
let delegate = App()
if let i = args.firstIndex(of: "--test-flicker"), args.count > i + 1 {
    app.setActivationPolicy(.accessory)
    let check = FlickerCheck()
    Task { @MainActor in exit(await check.run(delegate, movie: URL(fileURLWithPath: args[i + 1]), page: args.count > i + 2 ? URL(string: args[i + 2]) : nil) ? 0 : 1) }
    app.run()
}
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
