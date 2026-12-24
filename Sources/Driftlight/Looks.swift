import AppKit
import QuartzCore
import CoreImage

// MARK: - Lyric looks
// Whole-scene lyric styles (inspired by kinetic lyric videos): each look has its own backdrop and its own way of showing the
// words as they are sung. `classic` is the original LyricStage. Looks draw on a floating card, over the whole screen, or as
// bare text over the wallpaper. Everything is Core Animation with begin times, so nothing runs between line changes.

enum Look: String, CaseIterable {
    case videoPop, videoFocus, videoLetters, videoBehind, videoFreeze, videoPanels, videoShot, vinyl, sakura, metro, eclipse, fireflies, equalizer, nocturne, tide, hush, cadence, contact, classic, letters, frame, echo, flow, page, tiles, pop, neon, marquee, tunnel, karaoke, cutout, rhyme, comic, terminal, subtitle, depth, glass, poster, film, orbit, sticker, ribbon, flap, letter, fog, bubbles, arcade, stars, aurora, ink, papercut, lava, neonsign, chalk, sheet, billboard, collage, solo, arc, rise, drop, stretch, ramp, warp, marker, prism, cuts, polaroid, roadsign, receipt, bulbs, persona, callcard, code
    /// Album scenes share a measured layout and have their own motion.
    var isAlbum: Bool { [.vinyl, .sakura, .metro, .eclipse, .fireflies, .equalizer, .nocturne, .tide, .hush, .cadence].contains(self) }
    var stacks: Bool { [.contact, .polaroid, .collage, .sticker].contains(self) }
    var usesVideo: Bool { self == .film || self == .videoPop || self == .videoFocus || needsCopy }
    /// Draws with the video's own frames, so it needs a movie file: YouTube's player gives none.
    var needsCopy: Bool { [.videoLetters, .videoBehind, .videoFreeze, .videoPanels, .videoShot].contains(self) }
    /// The Auto "off" list with the frame looks added, for someone who had switched off every video look there was before them.
    static func keepingVideosOff(_ off: [String]) -> [String] {
        guard Set(["film", "videoPop", "videoFocus"]).isSubset(of: off) else { return off }
        return off + allCases.filter { $0.needsCopy && !off.contains($0.rawValue) }.map(\.rawValue)
    }
    var isCore: Bool { usesVideo || isAlbum || self == .contact || [.classic, .billboard, .collage, .solo, .arc, .rise, .drop, .stretch, .ramp, .warp, .marker, .prism, .cuts].contains(self) }
    /// Looks that run the whole width of the screen: they move up and down, but are never shrunk or moved sideways.
    var fixedLayout: Bool { [.persona, .subtitle, .page, .tiles, .marquee, .karaoke, .film, .ribbon, .flap, .sheet, .stars, .bubbles, .arc, .marker, .cuts].contains(self) }
    /// Drawn on a square grid, so never tilted.
    var upright: Bool { fixedLayout || self == .arcade || self == .terminal }
    /// The see-through things in a look's backdrop (stars, petals, bars) that stay when it is drawn over the wallpaper.
    var hasProps: Bool { [.arcade, .stars, .bubbles, .fog, .equalizer, .sakura, .fireflies, .metro, .eclipse, .nocturne, .tide].contains(self) }
    var title: String {
        switch self {
        case .vinyl: return "Vinyl"
        case .sakura: return "Cherry blossom"
        case .metro: return "Last train"
        case .eclipse: return "Eclipse"
        case .fireflies: return "Fireflies"
        case .equalizer: return "Soundcheck"
        case .nocturne: return "Nocturne"
        case .tide: return "Silk tide"
        case .hush: return "Hush"
        case .cadence: return "Cadence"
        case .contact: return "Photo strip"
        case .classic: return "Classic"
        case .letters: return "Giant letters"
        case .frame: return "Framed word"
        case .echo: return "Echo stack"
        case .flow: return "Bold flow"
        case .page: return "Paper page"
        case .tiles: return "Repeat tiles"
        case .pop: return "Colour words"
        case .neon: return "Neon sign"
        case .marquee: return "Marquee"
        case .tunnel: return "Tunnel"
        case .karaoke: return "Karaoke bar"
        case .cutout: return "Cover cut letters"
        case .rhyme: return "Rhyme colours"
        case .comic: return "Comic bubble"
        case .terminal: return "Terminal"
        case .subtitle: return "Lower third"
        case .depth: return "Depth of field"
        case .glass: return "Liquid glass"
        case .poster: return "Typographic poster"
        case .film: return "Cinematic film"
        case .videoPop: return "Video pop"
        case .videoFocus: return "Director’s focus"
        case .videoLetters: return "Video inside letters"
        case .videoBehind: return "Behind the singer"
        case .videoFreeze: return "Beat freeze"
        case .videoPanels: return "Split panels"
        case .videoShot: return "Shot colours"
        case .orbit: return "Orbit"
        case .sticker: return "Stickers"
        case .polaroid: return "Polaroid"
        case .roadsign: return "Road sign"
        case .receipt: return "Receipt"
        case .bulbs: return "Theatre lights"
        case .persona: return "Persona style"
        case .callcard: return "Calling card"
        case .code: return "Code editor"
        case .ribbon: return "Audio ribbon"
        case .flap: return "Split-flap board"
        case .letter: return "Handwritten letter"
        case .fog: return "Rain on glass"
        case .bubbles: return "Bubbles"
        case .arcade: return "Arcade"
        case .stars: return "Constellation"
        case .aurora: return "Aurora"
        case .ink: return "Ink in water"
        case .papercut: return "Paper cut"
        case .lava: return "Lava lamp"
        case .neonsign: return "Neon street sign"
        case .chalk: return "Chalkboard"
        case .sheet: return "Sheet music"
        case .billboard: return "Billboard"
        case .collage: return "Collage"
        case .solo: return "One word"
        case .arc: return "Arc"
        case .rise: return "Rise"
        case .drop: return "Drop"
        case .stretch: return "Stretch"
        case .ramp: return "Speed ramp"
        case .warp: return "Time warp"
        case .marker: return "Marked page"
        case .prism: return "Prism"
        case .cuts: return "Highlight edit"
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
    var speed = 1.0        // animation rate from the tempo: slower for chill songs, snappier for hype
    var beat: CGFloat = 0.02  // how hard the whole scene pulses on a beat
    var calm = true        // gentle motion: no camera zoom, beat pulses, flicker, spins or big slides
    var edit = false       // a fast or high-BPM song: motion on, whip and zoom cuts between lines
    var videoBackdrop = false
    var cut = false        // reel edit: a new look cuts in with a slide, zoom or push instead of a fade
    var hit: Int?          // a shouted line: the words slam in over the look's scenery, in one of `LookScene.hits` ways
    var arrive = 0.0       // the line shows this much later: a copy of it is still on its way from another screen
    var lane: CGFloat?     // a height the neighbouring screen has too: what runs off the side goes there
    var exit: CGVector?    // the old line slides this way, over the edge
    var rest: CGVector?    // another screen has the line: keep the scenery, and let the old line leave this way
}

final class LookScene {
    let host = CALayer()
    private let videos: VideoLibrary
    init(videos: VideoLibrary = .shared) { self.videos = videos }
    private(set) var video: VideoScreen?
    weak var desktop: NSWindow?
    private var youtube: YouTubePanel?
    var youTubePlaying: Bool { youtube?.playing == true }
    private(set) var playerFrame: CGRect?
    var videoEnabled = true {
        didSet { video?.enabled = videoEnabled; youtube?.enabled = videoEnabled }
    }
    func syncVideo(_ time: Double, offset: Double) {
        video?.sync(time, offset: offset)
        youtube?.sync(time+offset)
    }
    private func releaseVideo() {
        youtube?.stop()
        youtube = nil; playerFrame = nil
        video?.retire()
        video = nil
    }
    private var card: CALayer?, clip: CALayer?
    // the looks that draw with the video's own frames
    private var videoBack: CALayer?, videoHold: CALayer?  // the backdrop, and the part of it that is the movie
    private let effects = VideoEffects()
    private static let effectQueue = DispatchQueue(label: "video-effects", qos: .userInitiated)  // shared: Vision crashes when two screens start it at once
    private var working = false  // one frame at a time: a slow Mac skips frames instead of queueing them
    private let mirrors = NSHashTable<CALayer>.weakObjects()  // show the current frame
    private let fronts = NSHashTable<CALayer>.weakObjects()   // show the people cut out of it
    private let fills = NSHashTable<CALayer>.weakObjects()    // take the shot's colour
    private var warmed = false, waiting: CALayer?  // big words held back until the first cut-out, or they would cover the singer
    private var plate: CALayer?  // the frame the cut-out was made from, so the two always match
    private var strips: [CALayer] = []
    private var frozen: CALayer?, freezes: [DispatchWorkItem] = []
    private var shotColour: NSColor?, lastColour: CFTimeInterval = 0
    private var shout = false
    private var cardKey = ""
    private var line: CALayer?, prev: CALayer?
    private var hud = CALayer()  // what belongs to the screen and not to the line (score, page frame): stays put while the lyrics move
    private var hudPad: (top: CGFloat, bottom: CGFloat) = (0, 0), insets = NSEdgeInsets()
    private var score = (song: "", before: 0, line: 0)  // the arcade look's, in words
    private var keepsakes: [CALayer] = []
    private var lastBlock: CGFloat = 0
    private var last: (Look, LookContext, String, String, [Double], String, String)?

    // state of the line being built
    private var area = CGRect.zero, u: CGFloat = 0
    private var ink = NSColor.white, accent = NSColor.white, palette: [NSColor] = []
    private var mode = Backdrop.card, scale: CGFloat = 2, reduce = false, quiet = false
    private var cover: CGImage?, curLook = Look.classic, lastBeat: CFTimeInterval = 0
    private var rate = 1.0, beatAmp: CGFloat = 0.02, cutOn = false, calm = true, script = false, chalk = false, rounded = false, outlined = false
    private var ribbon: (line: CAShapeLayer, items: [(l: CALayer, x: CGFloat)])?
    private var phase: CGFloat = 0
    private var ribbonEnergy: CGFloat = 0.1
    private var spectrumBars: [CAShapeLayer] = []
    private var lastLook = Look.classic
    private var edit = false
    private var wordBoxes: [CALayer] = []  // every word drawn by `sungWord`, so a line can be bent along a curve
    private var warp: (kind: Int, amt: CGFloat) = (0, 0), bendShape = 0
    private var accent2 = NSColor.white  // a second tone of the song, for the last word of a line
    /// Full motion: off with Reduce Motion or the calm setting.
    private var lively: Bool { !reduce && !calm }
    private var pulseTargets: [CALayer] = []  // layers that bump harder on a beat (bars, rays)
    static var pulseOn = true
    private var words: [String] = [], d: [Double] = [], born: CFTimeInterval = 0

    private static let popBaseRaw: [NSColor] = [
        NSColor(srgbRed: 1.0, green: 0.16, blue: 0.27, alpha: 1), NSColor(srgbRed: 0.10, green: 0.18, blue: 1.0, alpha: 1),
        NSColor(srgbRed: 0.93, green: 1.0, blue: 0.0, alpha: 1), NSColor(srgbRed: 1.0, green: 0.35, blue: 0.75, alpha: 1),
        NSColor(srgbRed: 0.10, green: 0.85, blue: 0.60, alpha: 1), NSColor(srgbRed: 1.0, green: 0.55, blue: 0.10, alpha: 1)]
    /// A small tile of film grain, made once.
    private static let grain: NSColor = {
        let f = CIFilter(name: "CIRandomGenerator")!
        let img = f.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 128, height: 128))
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.4])
        guard let cg = CIContext().createCGImage(img, from: img.extent) else { return NSColor.white.withAlphaComponent(0.05) }
        return NSColor(patternImage: NSImage(cgImage: cg, size: NSSize(width: 128, height: 128)))
    }()
    private static let lime = NSColor(srgbRed: 0.93, green: 1.0, blue: 0.0, alpha: 1)

    // MARK: entry points

    static let hits = 4
    private static func classicKey(_ size: CGSize, _ accent: NSColor) -> String { "classic|\(size)|\(LyricStage.title)|\(accent)" }

    func show(_ scenery: Look, _ c: LookContext, _ cur: String, _ next: String, _ delays: [Double], roman: String = "", trans: String = "", born: CFTimeInterval, quiet: Bool = false) {
        let look = c.hit == nil ? scenery : .solo  // a hit brings its own type; everything around it stays the look's
        let toks = lyricTokens(cur)
        let source = scenery.usesVideo || (c.videoBackdrop && c.mode != .card && videos.nativeSource != nil) ? videos.url : nil
        let clipID = source.flatMap(YouTubeClip.id)
        if source == nil || youtube?.id != clipID || (clipID != nil && video != nil) { releaseVideo() }
        guard scenery != .classic || c.hit != nil, (!toks.isEmpty || source != nil || c.rest != nil), c.size.width > c.insets.left + c.insets.right + 100, c.size.height > c.insets.top + c.insets.bottom + 100 else { hide(); return }
        last = (scenery, c, cur, next, delays, roman, trans)
        let desk = scenery == .vinyl && VinylRoom.shared.always  // the room is the desktop already
        let eff: Backdrop = desk || (source != nil || scenery == .vinyl) && c.mode == .wallpaper ? .takeover : c.mode  // a room needs its walls
        self.born = born; scale = c.scale; reduce = c.reduce; mode = eff; accent = c.accent; palette = c.palette; self.quiet = quiet
        hitting = c.hit != nil  // its colours are used as they are
        cover = c.cover; curLook = look; edit = c.edit && !c.calm && !look.isAlbum && !look.stacks && !look.usesVideo; calm = c.calm; accent2 = otherTone(); rate = calm ? min(c.speed, 1) : c.speed; beatAmp = c.beat; cutOn = c.cut; pulseTargets = []; ribbon = nil; wordBoxes = []; script = look == .letter; chalk = look == .chalk; rounded = look.isCore && look != .marker && c.hit == nil; outlined = [.neon, .neonsign, .echo].contains(look)

        let ins = c.insets
        let availW = c.size.width - ins.left - ins.right, availH = c.size.height - ins.top - ins.bottom
        switch eff {
        case .takeover, .wallpaper: area = CGRect(origin: .zero, size: c.size)  // the same layout; only the backdrop differs
        case .card:
            let h = min(availH * 0.7, availW * 0.6 / 1.6)
            area = CGRect(x: ins.left + (availW - h * 1.6) / 2, y: ins.bottom + (availH - h) / 2, width: h * 1.6, height: h)
        }
        insets = eff == .card ? NSEdgeInsets() : ins
        if let clipID {
            if eff == .card {
                let height = min(availH*0.90, max(area.height, 410))
                let width = min(availW*0.93, max(area.width, 480))
                area = CGRect(x: ins.left+(availW-width)/2, y: ins.bottom+(availH-height)/2, width: width, height: height)
            }
            let fullPlayer = eff == .takeover && videos.fullYouTube && min(area.width, area.height) >= 200
            playerFrame = fullPlayer
                ? CGRect(origin: .zero, size: area.size)
                : YouTubeClip.frame(in: area.size, top: 0, takeoverInsets: eff == .takeover ? ins : nil)
            if let desktop, desktop.screen == NSScreen.screens.first, let frame = playerFrame {
                let rect = frame.offsetBy(dx: area.minX, dy: area.minY)
                if let youtube, youtube.captions == fullPlayer { youtube.place(parent: desktop, frame: rect) }
                else {
                    youtube?.stop()
                    youtube = YouTubePanel(id: clipID, parent: desktop, frame: rect, captions: fullPlayer)
                    youtube?.enabled = videoEnabled
                }
            } else if desktop != nil { playerFrame = nil }
        }
        u = area.height
        words = toks.map { $0.text }
        d = delays.count == words.count + 1 ? delays : (0...words.count).map { Double($0) * 0.45 }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let coverID = c.cover.map { Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
        let sceneID = source.map { "video:" + $0.absoluteString } ?? "\(scenery.rawValue)|\(coverID)"
        let key = scenery == .vinyl ? "room|\(desk)|\(eff.rawValue)|\(area.integral)" : scenery == .classic ? Self.classicKey(c.size, c.accent) : "\(LyricStage.title)|\(c.reduce)|\(sceneID)|\(eff.rawValue)|\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))"
        if card == nil || key != cardKey { buildCard(source == nil ? scenery : .film); cardKey = key }
        shout = LyricStage.isShout(cur)
        feedVideo()
        if toks.isEmpty || playerFrame == CGRect(origin: .zero, size: area.size) {
            if let line, let way = c.exit { LyricStage.slideAway(line, way, by: area.width) }
            else if let line, let way = c.rest, way != .zero, !reduce { leave(line, way) } else if let line { fade(line, 0.2) }
            line = nil
            if c.rest != nil {  // older lines this look keeps around go too: the song is on another screen now
                keepsakes.forEach { fade($0, 0.24) }; keepsakes = []
                if let p = prev { fade(p, 0.24) }; prev = nil
                hud.sublayers?.filter { $0.name == "next" }.forEach { fade($0, 0.24) }
            }
            CATransaction.commit()
            return
        }
        ink = inkColor(look)
        let old = line
        let pose = look == .code ? freezeCamera() : nil  // the editor goes on from where its camera was
        let g = CALayer()
        let phrase = CALayer()
        phrase.name = "phrase"
        phrase.frame = CGRect(origin: .zero, size: area.size)
        phrase.addSublayer(g)
        g.frame = CGRect(origin: .zero, size: area.size)
        if hud.superlayer === clip { hud.removeFromSuperlayer() }  // an older card keeps its own until it has faded
        hud = CALayer(); hud.name = "hud"; hud.frame = phrase.frame; hudPad = (0, 0)
        if eff == .wallpaper && !look.isCore && look != .code {  // the editor's camera moves all the time: its shadows are painted into the type
            for l in [g, hud] { l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.55; l.shadowRadius = u * 0.02; l.shadowOffset = CGSize(width: 0, height: -2) }
        }
        if !quiet { phraseIndex = (phraseIndex + 1) % 4 }
        var block: CGFloat = 0
        if let hit = c.hit { buildHit(g, hit) } else { switch look {
        case .vinyl: buildWallLine(g, toks)
        case .sakura, .metro, .eclipse, .fireflies, .equalizer, .nocturne, .tide, .hush, .cadence: buildAlbumLine(g, look, toks)
        case .contact: buildPolaroid(g, strip: true)
        case .letters: buildLetters(g)
        case .frame: buildFrame(g)
        case .echo: buildEcho(g)
        case .flow: block = buildFlow(g, next: next)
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
        case .glass: buildGlass(g, c.history, next)
        case .poster: buildPoster(g, next)
        case .film: buildFilm(g)
        case .videoPop, .videoFocus: buildVideoWords(g, focus: look == .videoFocus)
        case .videoPanels: buildVideoWords(g, focus: false); splitPanels()
        case .videoLetters: buildVideoLetters(g)
        case .videoBehind: buildBehind(g, in: phrase)
        case .videoFreeze: buildFreeze(g)
        case .videoShot: buildShot(g)
        case .orbit: buildOrbit(g)
        case .sticker: buildSticker(g)
        case .polaroid: buildPolaroid(g)
        case .roadsign: buildRoadSign(g)
        case .receipt: buildReceipt(g)
        case .bulbs: buildBulbs(g)
        case .persona: buildPersona(g)
        case .callcard: buildCallingCard(g)
        case .code: buildCode(g, c.history, next)
        case .ribbon: buildRibbon(g)
        case .flap: buildFlap(g)
        case .letter: buildLetter(g, c.history)
        case .fog: buildFog(g)
        case .bubbles: buildBubbles(g)
        case .arcade: buildArcade(g, next)
        case .stars: buildStars(g)
        case .aurora: buildAurora(g)
        case .ink: buildInk(g)
        case .papercut: buildPaperCut(g)
        case .lava: buildLava(g)
        case .neonsign: buildNeonSign(g)
        case .chalk: buildChalk(g, c.history)
        case .sheet: buildSheet(g)
        case .billboard: buildBillboard(g)
        case .collage: buildCollage(g)
        case .solo: buildSolo(g)
        case .arc: buildArc(g)
        case .rise: buildBillboard(g, rise: true)
        case .drop: buildCollage(g, drop: true)
        case .stretch: buildBillboard(g, stretch: true)
        case .ramp: buildBillboard(g, ramp: true)
        case .warp: buildWarp(g)
        case .marker: buildMarker(g, c.history, next)
        case .prism: buildBillboard(g, prism: true)
        case .cuts: buildCuts(g)
        case .classic: break
        } }
        if c.hit == nil, !look.usesVideo && look != .cuts && look != .subtitle && !look.isAlbum && !look.stacks && !reduce {
            if look.isCore && ![.marker, .arc, .ramp].contains(look) { bend() }
            let bleed = look == .tiles || look == .page  // drawn edge to edge: these only move inside themselves
            let wide = look.fixedLayout && (lively || (look != .marquee && look != .karaoke))  // a calm marquee is an ordinary block of words
            if !bleed { applyZone(g, k: look.isCore ? 1 : 0.8, wide: wide, warped: !look.upright) }
        }
        if c.hit == nil && edit && !quiet && !reduce && c.arrive == 0 && ![.ramp, .warp, .cuts, .marker].contains(look) {  // highlight edit: each line whips in from a side
            let a = CABasicAnimation(keyPath: "position.x"); a.isAdditive = true; a.fromValue = (Bool.random() ? 1 : -1) * area.width * 0.12; a.toValue = 0
            a.duration = 0.45; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.04, 0.95, 0.12, 1); a.beginTime = born; a.fillMode = .backwards
            phrase.add(a, forKey: "cutIn")
        }
        if let clip {
            if hud.sublayers != nil { clip.addSublayer(hud) }
            clip.addSublayer(phrase)
            let covered = look == .videoBehind && video != nil && roman.isEmpty && trans.isEmpty  // the singer can hide words: repeat the line small, in front
            compose(readings(covered ? cur : roman, trans), in: g, clip: phrase)
            if look == .code {
                if let notes = phrase.sublayers?.first(where: { $0.name == "readings" }) {  // they go along with the camera, or the code would run over them
                    let spot = g.convert(notes.position, from: phrase)
                    notes.transform = CATransform3DConcat(notes.transform, CATransform3DInvert(g.transform)); notes.position = spot
                    g.addSublayer(notes)
                }
                board = g; cameraFrom = pose; film()
            }
            if lively && c.hit == nil && (look == .marquee || look == .karaoke), let row = g.sublayers?.first {
                if let lane = c.lane {  // both screens have this height, so the strip runs on
                    let at = row.convert(CGPoint(x: 0, y: row.bounds.midY), to: phrase).y, reach = u * 0.14
                    g.position.y += min(max(lane, insets.bottom + reach), area.height - insets.top - reach) - at
                }
                if !quiet && !reduce {
                    let a = CABasicAnimation(keyPath: "position.x"); a.isAdditive = true; a.fromValue = area.width * 0.45; a.toValue = 0; a.duration = 0.5
                    a.timingFunction = CAMediaTimingFunction(controlPoints: 0.15, 0.75, 0.25, 1); a.beginTime = born; a.fillMode = .backwards
                    g.add(a, forKey: "enter")
                }
            }
            if !quiet {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.toValue = 1; fade.duration = c.hit != nil || pose != nil ? 0.03 : c.edit || c.arrive > 0 ? 0.12 : 0.26
                if c.arrive > 0 { fade.beginTime = born + c.arrive; fade.fillMode = .backwards }
                if c.hit == nil && c.edit && calm && !reduce && !look.stacks && look != .videoBehind {
                    let glide = CABasicAnimation(keyPath: "position.x")
                    glide.isAdditive = true; glide.fromValue = area.width * (phraseIndex%2 == 0 ? 0.025 : -0.025)
                    glide.toValue = 0; glide.duration = 0.29
                    glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.78, 0.18, 1)
                    phrase.add(glide, forKey: "glide")
                }
                phrase.add(fade, forKey: "phrase")
            }
        }
        CATransaction.commit()

        if let old {
            if quiet { old.removeFromSuperlayer() }
            else if let way = c.exit, !look.stacks { LyricStage.slideAway(old, way, by: area.width) }
            else if look.stacks && !reduce {
                old.sublayers?.first(where: { $0.name == "readings" })?.removeFromSuperlayer()
                keepsakes.append(old)
                if keepsakes.count > 2 { fade(keepsakes.removeFirst(), 0.32) }
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.48)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.28, 1))
                for (i, item) in keepsakes.reversed().enumerated() {
                    item.opacity = i == 0 ? 0.66 : 0.40
                    item.position = CGPoint(x: area.width * (i == 0 ? 0.21 : 0.79), y: u * (i == 0 ? 0.64 : 0.37))
                    item.transform = CATransform3DMakeScale(0.30, 0.30, 1)
                    item.transform = CATransform3DRotate(item.transform, i == 0 ? -0.10 : 0.09, 0, 0, 1)
                }
                CATransaction.commit()
            } else if look == .flow {  // the old line drifts up and stays as a faint ghost above the new one
                if let p = prev { fade(p, 0.25) }
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.35)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                old.position.y += (block + lastBlock) / 2 + u * 0.03
                old.opacity = 0.14
                CATransaction.commit()
                prev = old
            } else if lively && (lastLook == .ramp || lastLook == .warp) { speedOut(old, zoom: lastLook == .warp)
            } else { fade(old, c.hit != nil || pose != nil ? 0.08 : c.edit ? 0.14 : 0.26) }  // the editor's old line is in the new one already, a row higher
        }
        if c.hit != nil {  // nothing older stands around while it lands
            keepsakes.forEach { fade($0, 0.1) }; keepsakes = []
            if let p = prev { fade(p, 0.1) }; prev = nil
        }
        if look == .flow { lastBlock = block }
        line = phrase
        lastLook = look
    }

    /// Rate-limited pulses move the phrase and its readings together.
    func beat(energy: Double = 1) {
        guard Self.pulseOn, lively, !slides, !hitting, let g = curLook == .videoBehind ? line?.sublayers?.first : line else { return }  // never the cut-out singer
        let now = CACurrentMediaTime()
        guard now - lastBeat > 0.18 else { return }
        lastBeat = now
        let amp = beatAmp * CGFloat(min(max(energy, 0.6), 1.5))
        func bump(_ l: CALayer, _ by: CGFloat) {
            let k = CABasicAnimation(keyPath: "transform.scale")
            k.isAdditive = true; k.fromValue = by; k.toValue = 0; k.duration = 0.22; k.timingFunction = CAMediaTimingFunction(name: .easeOut)
            l.add(k, forKey: "beat")
        }
        bump(g, amp)
        for t in pulseTargets { bump(t, amp * 4) }
    }

    func classicBackdrop(size: CGSize, mode: Backdrop, accent: NSColor, cover: CGImage?, visible: Bool) {
        releaseVideo()
        guard visible, mode == .takeover else { hide(); return }
        let key = Self.classicKey(size, accent)
        guard key != cardKey else { return }
        last = nil; self.mode = mode; self.accent = accent; self.cover = cover
        palette = LyricStage.palette; accent2 = otherTone(); cutOn = false
        area = CGRect(origin: .zero, size: size); u = size.height
        buildCard(.classic); cardKey = key
    }

    func hide() {
        releaseVideo()
        guard let c = card else { return }
        dropVideoParts()
        spectrumBars.removeAll(); ribbon = nil
        keepsakes.removeAll(); card = nil; clip = nil; line = nil; prev = nil; cardKey = ""; last = nil
        fade(c, 0.3)
    }

    /// The clock was corrected mid-line: rebuild the current line's timing without replaying the entrance.
    func retime(_ delays: [Double]) {
        guard let l = last, card != nil else { return }
        show(l.0, l.1, l.2, l.3, delays, roman: l.5, trans: l.6, born: CACurrentMediaTime(), quiet: true)
    }

    /// Speed-ramp exit: the old line leaves at full speed, accelerating (sideways, or zooming through the screen).
    private func speedOut(_ old: CALayer, zoom: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.9, 0, 1, 0.6))
        CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
        if zoom { old.transform = CATransform3DConcat(old.transform, CATransform3DMakeScale(1.7, 1.7, 1)) }
        else { old.position.x += (Bool.random() ? 1 : -1) * area.width * 0.9 }
        old.opacity = 0
        CATransaction.commit()
    }

    /// The words of this line are about to fly to the screen on that side, so what is left of it leans the same way and goes.
    private func leave(_ old: CALayer, _ way: CGVector) {
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        CATransaction.setAnimationDuration(0.24)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
        CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
        old.position.x += way.dx * area.width * 0.06; old.position.y += way.dy * area.height * 0.06
        old.opacity = 0
        CATransaction.commit()
    }

    /// YouTube's player covers this whole screen, so no lyrics are drawn on it.
    var fillsWithPlayer: Bool { youtube != nil && playerFrame?.size == area.size }
    /// The line on screen, without its readings; nil between lines and on a screen that is resting.
    var shownLook: Look { hitting ? .ramp : curLook }  // a hit whips over to the next screen
    private(set) var hitting = false
    /// The line runs across the screen and off its sides.
    var slides: Bool { lively && !hitting && line != nil && (curLook == .marquee || curLook == .karaoke) }
    /// The classic look draws its own lines: one left here by a hit has to go.
    func clearLine() { if hitting, let l = line { fade(l, 0.14); line = nil; last = nil; hitting = false } }
    var shownLine: CALayer? { card == nil ? nil : line }

    private func fade(_ l: CALayer, _ dur: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(false)  // callers may be inside a transaction that switches animation off
        CATransaction.setAnimationDuration(dur)
        CATransaction.setCompletionBlock { l.removeFromSuperlayer() }
        l.opacity = 0
        CATransaction.commit()
    }

    // MARK: card and backdrops

    /// A full screen video backdrop is clear until its first frame (and again after its last), so what is behind shows instead of black.
    private func reveal(_ l: CALayer, _ on: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        CATransaction.setAnimationDuration(0.35)
        l.opacity = on ? 1 : 0
        CATransaction.commit()
    }

    private func buildCard(_ look: Look) {
        let hadCard = card != nil
        dropVideoParts()
        spectrumBars.removeAll()  // before `background`, which adds the new ones
        let bg = mode == .wallpaper ? props(look) : background(look)
        if let old = card {  // stays opaque underneath until the new card is in, so the wallpaper never shows through
            if mode == .wallpaper || bg?.opacity == 0 { fade(old, 0.2) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.60) { old.removeFromSuperlayer() } }
        }
        keepsakes.removeAll(); prev = nil; line = nil
        let card = CALayer()
        card.frame = area
        let clip = CALayer()
        clip.frame = card.bounds
        let radius = mode == .card ? u * 0.06 : 0
        clip.cornerRadius = radius
        clip.masksToBounds = true
        if mode == .card {
            card.shadowColor = NSColor.black.cgColor; card.shadowOpacity = 0.5; card.shadowRadius = u * 0.07
            card.shadowOffset = CGSize(width: 0, height: -u * 0.03)
            card.shadowPath = CGPath(roundedRect: card.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        if let bg { bg.frame = clip.bounds; clip.addSublayer(bg) }
        card.addSublayer(clip)
        host.addSublayer(card)
        self.card = card; self.clip = clip
        if cutOn && hadCard && mode == .card && lively {  // reel edit: the new scene cuts in over the old one
            let kind = Int.random(in: 0..<3)
            let t = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1)
            if kind == 2 {
                let z = CABasicAnimation(keyPath: "transform.scale"); z.fromValue = 1.35; z.toValue = 1; z.duration = 0.24; z.timingFunction = t
                let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 0; o.toValue = 1; o.duration = 0.18
                card.add(z, forKey: "cut"); card.add(o, forKey: "cutFade")
            } else {
                let m = CABasicAnimation(keyPath: kind == 0 ? "position.x" : "position.y")
                m.isAdditive = true; m.fromValue = kind == 0 ? area.width : -area.height; m.toValue = 0; m.duration = 0.3; m.timingFunction = t
                card.add(m, forKey: "cut")
            }
            return
        }
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = mode == .takeover ? 0.55 : 0.28
        if mode != .takeover || (video == nil && playerFrame == nil) { card.add(a, forKey: "in") }
        if lively && mode == .card {
            let s = CASpringAnimation(keyPath: "transform.scale"); s.fromValue = 0.93; s.toValue = 1
            s.damping = 14; s.stiffness = 200; s.mass = 1; s.duration = s.settlingDuration
            card.add(s, forKey: "pop")
        }
    }

    /// Over the wallpaper a look loses its painted backdrop and keeps only the things in it.
    private func props(_ look: Look) -> CALayer? {
        guard look.hasProps, let l = background(look) else { return nil }
        l.contents = nil; l.backgroundColor = nil; (l as? CAGradientLayer)?.colors = nil
        for bar in spectrumBars { bar.strokeColor = bar.strokeColor?.copy(alpha: 0.55) }  // drawn faint for a dark backdrop
        l.sublayers?.filter { $0.name == "wash" }.forEach { $0.removeFromSuperlayer() }
        return l
    }

    private func background(_ look: Look) -> CALayer? {
        func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CALayer {
            let l = CALayer(); l.backgroundColor = tone(srgbRed: r, green: g, blue: b, alpha: 1).cgColor; return l
        }
        func gradient(_ colors: [NSColor], radial: Bool) -> CALayer {
            let l = CAGradientLayer()
            l.colors = colors.map { $0.cgColor }
            if radial { l.type = .radial; l.startPoint = CGPoint(x: 0.5, y: 0.5); l.endPoint = CGPoint(x: 1, y: 1) }
            else { l.startPoint = CGPoint(x: 0.5, y: 1); l.endPoint = CGPoint(x: 0.5, y: 0) }
            return l
        }
        func calm() -> CALayer { mesh(alpha: 0.96, dark: 0.6) }
        /// A bead of water on glass: a faint lens with a dark lower edge and a bright speck of light at the top left.
        func bead(_ d: CGFloat) -> CALayer {
            let b = CAGradientLayer()
            b.type = .radial; b.startPoint = CGPoint(x: 0.42, y: 0.6); b.endPoint = CGPoint(x: 1, y: 0.05)
            b.colors = [NSColor.white.withAlphaComponent(0.03).cgColor, NSColor.white.withAlphaComponent(0.1).cgColor, NSColor.black.withAlphaComponent(0.34).cgColor]
            b.locations = [0, 0.65, 1]
            b.bounds = CGRect(x: 0, y: 0, width: d, height: d * 1.12); b.cornerRadius = d / 2
            b.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor; b.borderWidth = max(0.5, d * 0.04)
            let spec = CALayer()
            spec.backgroundColor = NSColor.white.withAlphaComponent(0.85).cgColor
            spec.bounds = CGRect(x: 0, y: 0, width: d * 0.26, height: d * 0.16); spec.cornerRadius = d * 0.08
            spec.position = CGPoint(x: d * 0.34, y: d * 0.86)
            b.addSublayer(spec)
            return b
        }
        func stars(_ l: CALayer, _ count: Int) {
            for _ in 0..<count {
                let d = CGFloat.random(in: 1.5...3.5)
                let st = CALayer()
                st.backgroundColor = NSColor.white.cgColor; st.bounds = CGRect(x: 0, y: 0, width: d, height: d); st.cornerRadius = d / 2
                st.position = CGPoint(x: CGFloat.random(in: 0...area.width), y: CGFloat.random(in: 0...area.height))
                st.opacity = Float.random(in: 0.2...0.8)
                if lively {
                    let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0.15; a.toValue = 0.9; a.duration = Double.random(in: 1.5...4)
                    a.autoreverses = true; a.repeatCount = .infinity; a.beginTime = CACurrentMediaTime() + Double.random(in: 0...2)
                    st.add(a, forKey: "twinkle")
                }
                l.addSublayer(st)
            }
        }
        switch look {
        case .vinyl:
            if VinylRoom.shared.always { return CALayer() }
            let l = RoomLayer(); l.frame = CGRect(origin: .zero, size: area.size); return l
        case .sakura, .metro, .eclipse, .fireflies, .equalizer, .nocturne, .tide, .hush, .cadence, .contact: return albumArt(look, size: area.size)
        case .billboard, .collage, .solo, .arc, .rise, .drop, .stretch, .ramp, .warp, .marker, .prism, .cuts:  // the song's own colours
            return mesh(alpha: 1, dark: 0.5)
        case .ribbon, .flap: return calm()
        case .ink: return gradient([tone(srgbRed: 0.03, green: 0.06, blue: 0.10, alpha: 1), tone(srgbRed: 0.01, green: 0.02, blue: 0.04, alpha: 1)], radial: false)
        case .neonsign: return gradient([tone(srgbRed: 0.10, green: 0.05, blue: 0.06, alpha: 1), tone(srgbRed: 0.02, green: 0.01, blue: 0.03, alpha: 1)], radial: false)
        case .sheet: return gradient([tone(srgbRed: 0.05, green: 0.06, blue: 0.10, alpha: 1), tone(srgbRed: 0.02, green: 0.02, blue: 0.04, alpha: 1)], radial: false)
        case .chalk:
            let l = gradient([tone(srgbRed: 0.08, green: 0.13, blue: 0.11, alpha: 1), tone(srgbRed: 0.03, green: 0.06, blue: 0.05, alpha: 1)], radial: false)
            for _ in 0..<5 {  // old chalk dust
                let d = u * CGFloat.random(in: 0.3...0.7)
                let dust = CAGradientLayer()
                dust.type = .radial; dust.startPoint = CGPoint(x: 0.5, y: 0.5); dust.endPoint = CGPoint(x: 1, y: 1)
                dust.colors = [NSColor.white.withAlphaComponent(0.05).cgColor, NSColor.clear.cgColor]
                dust.bounds = CGRect(x: 0, y: 0, width: d, height: d)
                dust.position = CGPoint(x: CGFloat.random(in: 0...area.width), y: CGFloat.random(in: 0...area.height))
                l.addSublayer(dust)
            }
            return l
        case .aurora:
            let l = gradient([tone(srgbRed: 0.01, green: 0.05, blue: 0.09, alpha: 1), tone(srgbRed: 0, green: 0.01, blue: 0.04, alpha: 1)], radial: false)
            let cols = [accent, second(.systemTeal), palette.count > 2 ? palette[2] : songColor(NSColor.systemGreen)]
            for (k, c) in cols.enumerated() {
                let band = CAGradientLayer()
                band.colors = [NSColor.clear.cgColor, c.withAlphaComponent(0.55).cgColor, NSColor.clear.cgColor]
                band.startPoint = CGPoint(x: 0.5, y: 0); band.endPoint = CGPoint(x: 0.5, y: 1)
                band.bounds = CGRect(x: 0, y: 0, width: area.width * 1.5, height: u * 0.4)
                band.position = CGPoint(x: area.width / 2, y: u * (0.55 + 0.12 * CGFloat(k)))
                band.transform = CATransform3DMakeRotation(k == 1 ? 0.12 : -0.1, 0, 0, 1)
                if let blur = CIFilter(name: "CIGaussianBlur") { blur.setValue(u * 0.05, forKey: kCIInputRadiusKey); band.filters = [blur] }
                if !reduce {
                    let dr = CABasicAnimation(keyPath: "position.x")
                    dr.fromValue = area.width / 2 - u * 0.3; dr.toValue = area.width / 2 + u * 0.3
                    dr.duration = 14 + 4 * Double(k); dr.autoreverses = true; dr.repeatCount = .infinity
                    dr.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    band.add(dr, forKey: "drift")
                }
                l.addSublayer(band)
            }
            return l
        case .lava:
            let l = gradient([tone(srgbRed: 0.09, green: 0.02, blue: 0.05, alpha: 1), tone(srgbRed: 0.02, green: 0, blue: 0.03, alpha: 1)], radial: false)
            for (k, c) in [accent, songColor(NSColor.systemOrange), songColor(NSColor.systemPink), songColor(NSColor.systemPurple)].enumerated() {
                let blob = CAGradientLayer()
                blob.type = .radial; blob.startPoint = CGPoint(x: 0.5, y: 0.5); blob.endPoint = CGPoint(x: 1, y: 1)
                blob.colors = [c.withAlphaComponent(0.55).cgColor, c.withAlphaComponent(0).cgColor]
                blob.bounds = CGRect(x: 0, y: 0, width: u * 0.8, height: u * 0.8)
                let home = CGPoint(x: area.width * (0.15 + 0.23 * CGFloat(k)), y: u * (0.3 + 0.2 * CGFloat(k % 2)))
                blob.position = home
                if !reduce {
                    let rise = CABasicAnimation(keyPath: "position.y")
                    rise.fromValue = home.y; rise.toValue = home.y + u * 0.35
                    rise.duration = 9 + 2.5 * Double(k); rise.autoreverses = true; rise.repeatCount = .infinity
                    rise.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    blob.add(rise, forKey: "rise")
                }
                l.addSublayer(blob)
            }
            return l
        case .papercut:
            let l = calm()
            for k in 0..<4 {  // back sheets lighter and higher, front sheets darker and lower
                let sheet = CAShapeLayer(), p = CGMutablePath()
                let y0 = u * (0.62 - 0.14 * CGFloat(k)), amp = u * 0.04, freq = 1.1 + 0.4 * Double(k)
                p.move(to: .zero); p.addLine(to: CGPoint(x: 0, y: y0))
                for i in 0...40 { let x = area.width * CGFloat(i) / 40; p.addLine(to: CGPoint(x: x, y: y0 + amp * CGFloat(sin(Double(x / area.width) * freq * 2 * .pi + Double(k))))) }
                p.addLine(to: CGPoint(x: area.width, y: 0)); p.closeSubpath()
                sheet.path = p
                sheet.fillColor = (accent.blended(withFraction: 0.55 + 0.1 * CGFloat(k), of: .black) ?? .darkGray).cgColor
                sheet.shadowColor = NSColor.black.cgColor; sheet.shadowOpacity = 0.5; sheet.shadowRadius = u * 0.02; sheet.shadowOffset = CGSize(width: 0, height: u * 0.012)
                l.addSublayer(sheet)
            }
            return l
        case .letter: return gradient([tone(srgbRed: 0.14, green: 0.10, blue: 0.07, alpha: 1), tone(srgbRed: 0.04, green: 0.03, blue: 0.03, alpha: 1)], radial: false)
        case .fog:  // a rainy window at night: out-of-focus lights behind, glass beads on it, a few beads sliding down with a clear trail
            let l = gradient([tone(srgbRed: 0.08, green: 0.11, blue: 0.16, alpha: 1), tone(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: 1)], radial: false)
            let lights: [NSColor] = (palette.isEmpty ? [.systemOrange, .systemTeal, .systemPink, .systemYellow] : palette + [.systemOrange])
            for _ in 0..<9 {
                let c = lights.randomElement()!
                let d = u * CGFloat.random(in: 0.1...0.28)
                let blob = CAGradientLayer()
                blob.name = "wash"
                blob.type = .radial; blob.startPoint = CGPoint(x: 0.5, y: 0.5); blob.endPoint = CGPoint(x: 1, y: 1)
                blob.colors = [c.withAlphaComponent(0.42).cgColor, c.withAlphaComponent(0.1).cgColor, c.withAlphaComponent(0).cgColor]
                blob.locations = [0, 0.6, 1]
                blob.bounds = CGRect(x: 0, y: 0, width: d, height: d)
                blob.position = CGPoint(x: CGFloat.random(in: 0...area.width), y: CGFloat.random(in: 0...area.height * 0.8))
                l.addSublayer(blob)
            }
            for _ in 0..<90 {  // beads resting on the glass, mostly tiny
                let b = bead(u * CGFloat.random(in: 0.004...0.016) * CGFloat.random(in: 0.6...1.4))
                b.position = CGPoint(x: CGFloat.random(in: 0...area.width), y: CGFloat.random(in: 0...area.height))
                l.addSublayer(b)
            }
            for _ in 0..<9 {  // beads that slide, stop, slide again, leaving a clear trail
                let d = u * CGFloat.random(in: 0.018...0.034)
                let x = CGFloat.random(in: 0.04...0.96) * area.width, y0 = area.height * CGFloat.random(in: 0.7...1.0), len = area.height * CGFloat.random(in: 0.5...0.95)
                let fr: [CGFloat] = [0, 0.2, 0.23, 0.55, 0.58, 1]
                let times: [NSNumber] = [0, 0.25, 0.35, 0.65, 0.75, 1]
                let dur = Double.random(in: 9...16), t0 = CACurrentMediaTime() - Double.random(in: 0...dur)
                let trail = CAShapeLayer(), tp = CGMutablePath()
                tp.move(to: CGPoint(x: x, y: y0)); tp.addLine(to: CGPoint(x: x, y: y0 - len))
                trail.path = tp; trail.strokeColor = NSColor.white.withAlphaComponent(0.07).cgColor; trail.fillColor = nil; trail.lineWidth = d * 0.36; trail.lineCap = .round
                let b = bead(d); b.position = CGPoint(x: x, y: y0)
                l.addSublayer(trail); l.addSublayer(b)
                if reduce { b.position.y = y0 - len * 0.3; trail.strokeEnd = 0.3; continue }
                func run(_ layer: CALayer, _ a: CAKeyframeAnimation) {
                    let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0.0, 1.0, 1.0, 0.0]; fade.keyTimes = [0, 0.04, 0.94, 1]
                    let grp = CAAnimationGroup(); grp.animations = [a, fade]; grp.duration = dur; grp.repeatCount = .infinity; grp.beginTime = t0
                    layer.add(grp, forKey: "slide")
                }
                let move = CAKeyframeAnimation(keyPath: "position.y"); move.values = fr.map { y0 - len * $0 }; move.keyTimes = times
                move.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 5)
                let draw = CAKeyframeAnimation(keyPath: "strokeEnd"); draw.values = fr; draw.keyTimes = times
                draw.timingFunctions = move.timingFunctions
                run(b, move); run(trail, draw)
            }
            return l
        case .bubbles:
            let l = gradient([tone(srgbRed: 0.03, green: 0.12, blue: 0.18, alpha: 1), tone(srgbRed: 0.01, green: 0.03, blue: 0.07, alpha: 1)], radial: false)
            for _ in 0..<8 {  // tiny bubbles drifting up all the time
                let d = u * CGFloat.random(in: 0.012...0.03)
                let b = CALayer()
                b.bounds = CGRect(x: 0, y: 0, width: d, height: d); b.cornerRadius = d / 2
                b.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor; b.borderWidth = 1
                let x = CGFloat.random(in: 0...area.width)
                b.position = CGPoint(x: x, y: CGFloat.random(in: 0...area.height))
                if lively {
                    let rise = CABasicAnimation(keyPath: "position.y")
                    rise.fromValue = -d; rise.toValue = area.height + d; rise.duration = Double.random(in: 12...22); rise.repeatCount = .infinity
                    rise.beginTime = CACurrentMediaTime() - Double.random(in: 0...12)
                    b.add(rise, forKey: "rise")
                }
                l.addSublayer(b)
            }
            return l
        case .arcade:
            let l = gradient([tone(srgbRed: 0.03, green: 0.02, blue: 0.12, alpha: 1), tone(srgbRed: 0, green: 0, blue: 0.05, alpha: 1)], radial: false)
            stars(l, 40); return l
        case .stars:
            let l = gradient([tone(srgbRed: 0.02, green: 0.03, blue: 0.10, alpha: 1), tone(srgbRed: 0, green: 0, blue: 0.03, alpha: 1)], radial: false)
            stars(l, 70); return l
        case .letters: return calm()
        case .frame: return calm()
        case .echo: return gradient([tone(srgbRed: 0.02, green: 0.02, blue: 0.04, alpha: 1), tone(srgbRed: 0.08, green: 0.02, blue: 0.10, alpha: 1)], radial: false)
        case .flow: return calm()
        case .page: return calm()
        case .tiles: return calm()
        case .neon: return solid(0.03, 0.03, 0.05)
        case .marquee: return solid(0.05, 0.05, 0.07)
        case .tunnel: return gradient([tone(srgbRed: 0.12, green: 0.11, blue: 0.22, alpha: 1), .black], radial: true)
        case .karaoke: return solid(0.08, 0.04, 0.14)
        case .cutout: return solid(0.07, 0.07, 0.09)
        case .rhyme: return solid(0.05, 0.06, 0.12)
        case .terminal: return solid(0.02, 0.05, 0.03)
        case .code: return solid(0.025, 0.027, 0.032)
        case .depth: return gradient([tone(srgbRed: 0.10, green: 0.10, blue: 0.14, alpha: 1), tone(srgbRed: 0.02, green: 0.02, blue: 0.04, alpha: 1)], radial: true)
        case .subtitle:
            return mesh(alpha: 1, dark: 0.6)
        case .comic:
            let l = calm()
            let dots = CAReplicatorLayer()
            let step = u * 0.06
            dots.instanceCount = Int(area.width / step) + 2
            dots.instanceTransform = CATransform3DMakeTranslation(step, 0, 0)
            let col = CAReplicatorLayer()
            col.instanceCount = Int(area.height / step) + 2
            col.instanceTransform = CATransform3DMakeTranslation(0, step, 0)
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: step * 0.42, height: step * 0.42); dot.cornerRadius = step * 0.21
            dot.position = CGPoint(x: step / 2, y: step / 2); dot.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
            dots.addSublayer(dot); col.addSublayer(dots); l.addSublayer(col)
            return l
        case .pop: return calm()
        case .poster: return calm()
        case .orbit: return solid(0.05, 0.06, 0.10)
        case .persona: return solid(0.04, 0.0, 0.02)
        case .sticker, .polaroid, .roadsign, .receipt, .bulbs, .callcard: return calm()
        case .glass:
            let l = solid(0.04, 0.04, 0.08)
            let cols = [accent, second(.systemTeal), palette.count > 2 ? palette[2] : songColor(NSColor.systemPurple)]
            for (k, c) in cols.enumerated() {
                let blob = CAGradientLayer()
                blob.type = .radial; blob.startPoint = CGPoint(x: 0.5, y: 0.5); blob.endPoint = CGPoint(x: 1, y: 1)
                blob.colors = [c.withAlphaComponent(0.85).cgColor, c.withAlphaComponent(0).cgColor]
                blob.bounds = CGRect(x: 0, y: 0, width: u * 1.1, height: u * 1.1)
                let home = CGPoint(x: area.width * (0.2 + 0.3 * CGFloat(k)), y: u * (0.3 + 0.25 * CGFloat(k % 2)))
                blob.position = home
                let drift = CABasicAnimation(keyPath: "position")
                drift.fromValue = NSValue(point: home); drift.toValue = NSValue(point: CGPoint(x: home.x + u * 0.5 * (k % 2 == 0 ? 1 : -1), y: home.y + u * 0.3))
                drift.duration = 9 + Double(k) * 3; drift.autoreverses = true; drift.repeatCount = .infinity
                drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                blob.add(drift, forKey: "drift")
                l.addSublayer(blob)
            }
            return l
        case .film, .videoPop, .videoFocus, .videoLetters, .videoBehind, .videoFreeze, .videoPanels, .videoShot:
            let l = mesh(alpha: 1, dark: 0.50)
            l.bounds = CGRect(origin: .zero, size: area.size)
            if mode == .takeover, let youtube {
                l.opacity = youtube.playing ? 1 : 0
                youtube.onPlaying = { [weak self, weak l] in if let l { self?.reveal(l, true) } }
            }
            if let source = videos.url, YouTubeClip.id(source) == nil {
                let screen = video ?? VideoScreen()
                video = screen
                let hold = CALayer()
                hold.frame = l.bounds
                l.insertSublayer(hold, at: 0)
                videoBack = l; videoHold = hold
                if mode == .takeover { l.opacity = screen.picture && !ownsVideo ? 1 : 0 }
                screen.onPicture = { [weak self] on in
                    self?.stageVideo()
                    if !on { self?.mirrors.allObjects.forEach { $0.contents = nil } }  // no stale frame inside the letters
                }
                screen.enabled = videoEnabled
                screen.mount(source, in: hold)
                let scrim = CAGradientLayer()
                scrim.frame = l.bounds
                let opacity: [CGFloat] = mode == .takeover ? [0.45, 0.13, 0.035] : [0.74, 0.24, 0.07]
                scrim.colors = opacity.map { NSColor.black.withAlphaComponent($0).cgColor }
                scrim.locations = [0, 0.44, 1]
                l.addSublayer(scrim)
                // Let the picture run to all four edges. Keep the signature film
                // treatment for cards and the artwork fallback only.
                if mode == .takeover { return l }
            }
            let vig = CAGradientLayer()
            vig.type = .radial; vig.startPoint = CGPoint(x: 0.5, y: 0.5); vig.endPoint = CGPoint(x: 1, y: 1)
            vig.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.75).cgColor]
            vig.frame = CGRect(origin: .zero, size: area.size)
            let warm = CALayer(); warm.frame = vig.frame; warm.backgroundColor = tone(srgbRed: 0.35, green: 0.22, blue: 0.10, alpha: 0.22).cgColor
            l.addSublayer(warm); l.addSublayer(vig)
            let grain = CALayer()
            grain.frame = CGRect(x: -20, y: -20, width: area.width + 40, height: area.height + 40)
            grain.backgroundColor = Self.grain.cgColor; grain.opacity = video == nil ? 0.12 : 0.035
            if lively {
                let j = CAKeyframeAnimation(keyPath: "position")
                let c = grain.position
                j.values = (0..<6).map { _ in NSValue(point: CGPoint(x: c.x + CGFloat.random(in: -14...14), y: c.y + CGFloat.random(in: -14...14))) }
                j.calculationMode = .discrete; j.duration = 0.4; j.repeatCount = .infinity
                grain.add(j, forKey: "jitter")
            }
            l.addSublayer(grain)
            for top in [true, false] where playerFrame == nil {
                let bar = CALayer(); bar.backgroundColor = NSColor.black.cgColor
                bar.frame = CGRect(x: 0, y: top ? area.height * 0.9 : 0, width: area.width, height: area.height * 0.1)
                l.addSublayer(bar)
            }
            return l
        case .classic: return mesh(alpha: 1, dark: 0.62)
        }
    }

    private func inkColor(_ look: Look) -> NSColor {
        if look == .terminal { return tone(srgbRed: 0.35, green: 1.0, blue: 0.5, alpha: 1) }
        return .white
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
        if chalk, let f = NSFont(name: "ChalkboardSE-Bold", size: size) ?? NSFont(name: "Noteworthy-Bold", size: size) { return f }
        if script, let f = NSFont(name: "SnellRoundhand-Bold", size: size) ?? NSFont(name: "BradleyHandITCTT-Bold", size: size) { return f }
        var f = NSFont.systemFont(ofSize: size, weight: weight)
        if outlined, let f = NSFont(name: weight >= .bold ? "AvenirNext-Bold" : "AvenirNext-DemiBold", size: size) { return f }  // outline-only text needs a font without overlapping contours
        if rounded, let dsc = f.fontDescriptor.withDesign(.rounded), let r = NSFont(descriptor: dsc, size: size) { f = r }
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
        var color = color
        var isKey = false
        if !curLook.isAlbum, !hitting, !palette.isEmpty, let rgb = color.usingColorSpace(.sRGB) {
            var h: CGFloat = 0, sat: CGFloat = 0, br: CGFloat = 0, al: CGFloat = 0
            rgb.getHue(&h, saturation: &sat, brightness: &br, alpha: &al)
            if br > 0.8 && sat < 0.2 {  // white text takes a tint of the cover, and the key word the cover's colour with a highlighter like Classic
                if size > u * 0.07, outline == nil, let k = keyWord(), Self.letters(s) == Self.letters(words[k]) { isKey = true; color = lighter(accent).withAlphaComponent(al) }
                else { color = (rgb.blended(withFraction: 0.2, of: accent) ?? rgb) }
            }
        }
        var attrs: [NSAttributedString.Key: Any] = [.font: font(size, weight, serif, mono), .foregroundColor: color]
        if let o = outline { attrs[.strokeColor] = o; attrs[.strokeWidth] = outlineWidth }
        let a = NSAttributedString(string: s, attributes: attrs)
        let sz = a.size()
        let w = ceil(sz.width) + 2, h = ceil(sz.height)
        let l = LyricText(a, box: CGRect(x: 0, y: 0, width: w, height: h), align: .center, scale: scale)
        if isKey { l.mark = accent.withAlphaComponent(0.3).cgColor }  // the highlighter stroke
        return Txt(l: l, w: w, h: h)
    }
    private static func letters(_ s: String) -> String { s.lowercased().filter { $0.isLetter } }
    /// The whole word in `dim` with its first `upto` characters in `lit`: one layer, so nothing shifts as letters light up.
    private func txtLit(_ s: String, _ size: CGFloat, lit: NSColor, dim: NSColor, upto: Int, weight: NSFont.Weight = .bold) -> Txt {
        let a = NSMutableAttributedString(string: s, attributes: [.font: font(size, weight, false), .foregroundColor: dim])
        let n = Array(s).prefix(upto).reduce(0) { $0 + String($1).utf16.count }
        a.addAttribute(.foregroundColor, value: lit, range: NSRange(location: 0, length: n))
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
        if flicker && lively && dur > 0.45 {
            let raw = [0.0, 0.04, 0.08, 0.12, 0.18].map { min($0, dur * 0.45) }
            a.values = [0.0, 0.65, 0.84, 0.92, 1.0, 1.0]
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
        let from = calm ? to + (from - to) * 0.3 : from  // calm: a gentle ease-in, not a punch
        let a = CASpringAnimation(keyPath: path)
        a.fromValue = from; a.toValue = to; a.damping = damping * CGFloat(rate); a.stiffness = stiffness * CGFloat(rate * rate); a.mass = 1; a.isAdditive = additive
        a.duration = a.settlingDuration; a.beginTime = born + s; a.fillMode = .backwards
        l.add(a, forKey: "\(path)@\(s)")
    }
    /// Starts `from` away from rest and eases to it.
    private func slide(_ l: CALayer, _ path: String, from: CGFloat, at s: Double, dur: Double = 0.22) {
        guard !reduce else { return }
        let from = calm ? from * 0.35 : from
        let a = CABasicAnimation(keyPath: path); a.isAdditive = true; a.fromValue = from; a.toValue = 0; a.duration = dur / rate
        a.timingFunction = CAMediaTimingFunction(name: .easeOut); a.beginTime = born + s; a.fillMode = .backwards
        l.add(a, forKey: "\(path)@\(s)")
    }

    private func luminance(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB) ?? c
        return 0.299 * s.redComponent + 0.587 * s.greenComponent + 0.114 * s.blueComponent
    }
    /// Re-hues a colour a look was drawn with to the playing song's album colours: its brightness and (scaled) saturation stay,
    /// its hue becomes one of the cover's tones, picked by where the original sits on the colour wheel. Without a cover it is unchanged.
    private func songColor(_ c: NSColor) -> NSColor {
        guard !palette.isEmpty, let rgb = c.usingColorSpace(.sRGB) else { return c }
        var h: CGFloat = 0, sat: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
        rgb.getHue(&h, saturation: &sat, brightness: &br, alpha: &a)
        let tone = palette[Int(h * 3) % palette.count]
        if sat < 0.12 { return br < 0.5 ? (rgb.blended(withFraction: 0.14, of: tone) ?? rgb) : rgb }  // dark neutrals pick up a hint of the song
        var th: CGFloat = 0, ts: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        (tone.usingColorSpace(.sRGB) ?? tone).getHue(&th, saturation: &ts, brightness: &tb, alpha: &ta)
        return NSColor(hue: th, saturation: min(1, sat * max(0.55, ts)), brightness: br, alpha: a)
    }
    private func tone(srgbRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) -> NSColor { songColor(NSColor(srgbRed: r, green: g, blue: b, alpha: a)) }
    private var popBase: [NSColor] { Self.popBaseRaw.map(songColor) }

    private func second(_ fallback: NSColor) -> NSColor { palette.count > 1 ? palette[1] : fallback }

    // MARK: looks

    /// A word's letters that get a big letter of their own (not punctuation), as indices into the word.
    private func spellable(_ i: Int) -> [Int] {
        let all = Array(words[i])
        return all.indices.filter { all[$0].isLetter || all[$0].isNumber }
    }

    /// A short word is spelled one huge letter at a time with the whole word under it, lighting up as it goes; a long or
    /// fast word is shown whole and huge instead, because letters flashing by faster than they can be read are noise.
    private func buildLetters(_ g: CALayer) {
        let cx = area.width / 2
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let idx = spellable(i)
            let m = idx.count
            let sp = m > 0 ? spoken(i, chars: m) / Double(m) : 0
            if m == 0 || m > 6 || sp < 0.09 {
                let t = txt(words[i], fit(words[i], u * 0.5, maxW: area.width * 0.88), ink)
                place(t, cx, u * 0.52, in: g); window(t.l, s, e)
                spring(t.l, "transform.scale", from: 0.7, to: 1, at: s, damping: 11, stiffness: 320)
                continue
            }
            let all = Array(words[i])
            let sz = fit(words[i], u * 0.1, maxW: area.width * 0.8, weight: .bold)
            for (j, k) in idx.enumerated() {
                let ls = s + Double(j) * sp, le = j == m - 1 ? e : ls + sp
                let big = txt(String(all[k]), u * 0.62, ink)
                place(big, cx, u * 0.62, in: g); window(big.l, ls, le)
                spring(big.l, "transform.scale", from: 0.55, to: 1, at: ls, damping: 11, stiffness: 320)
                let small = txtLit(words[i], sz, lit: ink, dim: ink.withAlphaComponent(0.3), upto: j == m - 1 ? all.count : k + 1)
                place(small, cx, u * 0.24, in: g); window(small.l, ls, le)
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
            if lively {
                for t in 1...6 {  // smear: faint copies trailing above
                    let tr = txt(words[i], size, col)
                    place(tr, cx, cy, in: g)
                    tr.l.opacity = 0
                    let pos = CABasicAnimation(keyPath: "position.y")
                    pos.isAdditive = true; pos.fromValue = drop + CGFloat(t) * u * 0.05; pos.toValue = 0
                    let op = CABasicAnimation(keyPath: "opacity"); op.fromValue = 0.46 - 0.065 * Double(t); op.toValue = 0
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
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let size = fit(words[i], u * 0.16, maxW: area.width * 0.82)
            let main = txt(words[i], size, ink)
            main.l.shadowColor = accent.cgColor; main.l.shadowOpacity = 0.5; main.l.shadowRadius = size * 0.08; main.l.shadowOffset = .zero
            place(main, cx, cy, in: g); window(main.l, s, e)
            spring(main.l, "transform.scale", from: 1.25, to: 1, at: s, damping: 12, stiffness: 260)
            for j in 1...2 {  // outlined copies stacked above and below, each stepping a little sideways, shot out of the word
                for dir in [CGFloat(1), -1] {
                    let off = dir * CGFloat(j) * size * 0.8
                    let gh = txt(words[i], size, .clear, outline: (j == 1 ? accent : accent2).withAlphaComponent(j == 1 ? 0.85 : 0.45), outlineWidth: 3)
                    place(gh, cx + dir * CGFloat(j) * size * 0.05, cy + off, in: g)
                    window(gh.l, s + 0.04 * Double(j), e)
                    slide(gh.l, "position.y", from: -off, at: s + 0.03 * Double(j), dur: 0.24)
                }
            }
        }
    }

    private struct Flow { var size: CGFloat; var rows: [[Int]]; var widths: [CGFloat]; var rowW: [CGFloat]; var gap: CGFloat; var lineH: CGFloat; var block: CGFloat }

    /// Flows the words into rows no wider than `maxW`, shrinking the type until the block is no taller than `maxH`.
    private func flowFit(_ size0: CGFloat, maxW: CGFloat, maxH: CGFloat, weight: NSFont.Weight = .heavy, lineK: CGFloat = 1.02, serif: Bool = false, gapK: CGFloat = 0.26, spaces: [Bool]? = nil) -> Flow {
        var size = size0
        var f = Flow(size: size, rows: [[]], widths: [], rowW: [0], gap: 0, lineH: 0, block: 0)
        for _ in 0..<6 {
            let widths = words.map { measure($0, size, weight: weight, serif: serif) }
            var rows: [[Int]] = [[]], rowW: [CGFloat] = [0]
            let gap = size * gapK
            for i in words.indices {
                let gap = spaces?[i] == false ? 0 : gap
                if !rows[rows.count - 1].isEmpty && rowW[rowW.count - 1] + gap + widths[i] > maxW { rows.append([]); rowW.append(0) }
                rowW[rowW.count - 1] += (rows[rows.count - 1].isEmpty ? 0 : gap) + widths[i]
                rows[rows.count - 1].append(i)
            }
            let lineH = size * lineK
            f = Flow(size: size, rows: rows, widths: widths, rowW: rowW, gap: gap, lineH: lineH, block: lineH * CGFloat(rows.count))
            let widest = rowW.max() ?? 0
            if f.block <= maxH && widest <= maxW { break }
            size *= min(0.88, maxW / max(1, widest))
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
    private func buildFlow(_ g: CALayer, colors: [NSColor]? = nil, chip chipOverride: NSColor? = nil, next: String = "") -> CGFloat {
        let n = words.joined(separator: " ").utf16.count
        let f = flowFit(u * (n <= 14 ? 0.30 : n <= 28 ? 0.23 : n <= 48 ? 0.18 : 0.14), maxW: area.width * 0.9, maxH: u * 0.8)
        let spots = flowSpots(f, centerY: area.height / 2)
        let chipColor = chipOverride ?? accent.withAlphaComponent(0.4)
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
        if !next.isEmpty {  // the next line waits faintly underneath
            let size = fit(next, f.size * 0.85, maxW: area.width * 0.9)
            let t = txt(next, size, ink.withAlphaComponent(0.13))
            place(t, (area.width - (f.rowW.max() ?? 0)) / 2 + t.w / 2, (area.height - f.block) / 2 - size * 0.6, in: g)
        }
        return f.block
    }

    /// The song as a dense page of small serif text with the camera pushed in on the line being sung: the words light up with a
    /// marker as they are sung, the last words of earlier lines stay marked, and the rest of the page is texture around it.
    private func buildPage(_ g: CALayer, _ history: [String], _ next: String) {
        let size = u * 0.034, space = size * 0.3, pitch = size * 1.45
        let maxW = area.width * 0.92, x0 = area.width * 0.04
        struct Tok { var text: String; var role: Int }  // 0 page text, 1 current line, 2 earlier line's marked phrase
        func toks(_ line: String, _ role: Int, markLast: Int = 0) -> [Tok] {
            let w = lyricTokens(line).map { $0.text }
            return w.enumerated().map { Tok(text: $0.element, role: markLast > 0 && $0.offset >= w.count - markLast ? 2 : role) }
        }
        let past = history.suffix(30).flatMap { toks($0, 0, markLast: 3) }
        let after = toks(next, 0)
        let src = (past.map { Tok(text: $0.text, role: 0) } + words.map { Tok(text: $0, role: 0) } + after)
        var pre = past, post = after
        while pre.count < 300 { pre.insert(contentsOf: src, at: 0) }
        while post.count < 300 { post.append(contentsOf: src) }
        let all = pre + words.map { Tok(text: $0, role: 1) } + post
        let firstCur = pre.count
        // wrap into rows
        var rows: [[Int]] = [[]]
        var rw: CGFloat = 0
        let widths = all.map { measure($0.text, size, weight: .regular, serif: true) }
        for i in all.indices {
            if !rows[rows.count - 1].isEmpty && rw + space + widths[i] > maxW { rows.append([]); rw = 0 }
            rw += (rows[rows.count - 1].isEmpty ? 0 : space) + widths[i]
            rows[rows.count - 1].append(i)
        }
        let rowOfCur = rows.firstIndex { $0.contains(firstCur) } ?? 0
        let ink = self.ink
        let lineY = [0.62, 0.38, 0.72, 0.46][phraseIndex]
        let low = insets.bottom + u * 0.065 + pitch / 2, high = area.height - insets.top - u * 0.065 - pitch / 2
        var anchorX = area.width / 2
        var chipSpots: [(i: Int, x: CGFloat, y: CGFloat)] = []
        for (r, row) in rows.enumerated() {
            let y = u * lineY + CGFloat(rowOfCur - r) * pitch
            if y < low || y > high { continue }
            let str = NSMutableAttributedString()
            for (k, i) in row.enumerated() {
                let tok = all[i]
                let col: NSColor = tok.role == 1 ? .clear : ink.withAlphaComponent(tok.role == 2 ? 0.8 : 0.4)
                str.append(NSAttributedString(string: (k > 0 ? " " : "") + tok.text, attributes: [.font: font(size, .regular, true), .foregroundColor: col]))
                let prefix = str.string
                let end = measure(prefix, size, weight: .regular, serif: true)
                let cx = x0 + end - widths[i] / 2
                if tok.role != 0 { chipSpots.append((i, cx, y)) }
                if i == firstCur { anchorX = cx }
            }
            let w = ceil(str.size().width) + 2, h = ceil(str.size().height)
            let l = LyricText(str, box: CGRect(x: 0, y: 0, width: w, height: h), align: .left, scale: scale)
            l.position = CGPoint(x: x0 + w / 2, y: y)
            g.addSublayer(l)
        }
        for (i, cx, y) in chipSpots {
            let tok = all[i]
            let chip = CALayer()
            chip.backgroundColor = accent.withAlphaComponent(tok.role == 1 ? 0.45 : 0.22).cgColor
            chip.bounds = CGRect(x: 0, y: 0, width: widths[i], height: size * 1.1)
            if tok.role == 2 { chip.position = CGPoint(x: cx, y: y); g.addSublayer(chip); continue }
            chip.anchorPoint = CGPoint(x: 0, y: 0.5)
            chip.position = CGPoint(x: cx - widths[i] / 2, y: y)
            g.addSublayer(chip)
            let k = i - firstCur
            let a = CABasicAnimation(keyPath: "transform.scale.x"); a.fromValue = 0; a.toValue = 1
            a.duration = max(0.1, spoken(k, chars: words[k].count)); a.beginTime = born + start(k); a.fillMode = .backwards
            chip.add(a, forKey: "mark")
            let t = txt(tok.text, size, ink, weight: .medium, serif: true)
            place(t, cx, y, in: g)
        }
        // camera: push in on the sung line
        let zoom: CGFloat = 1.12
        g.anchorPoint = CGPoint(x: min(max(anchorX / area.width, 0.2), 0.8), y: 0.5)
        g.position = CGPoint(x: g.anchorPoint.x * area.width, y: area.height / 2)
        g.transform = CATransform3DMakeScale(lively ? zoom : 1, lively ? zoom : 1, 1)
        if lively && !quiet {
            let z = CABasicAnimation(keyPath: "transform.scale"); z.fromValue = 1.0; z.toValue = zoom; z.duration = 0.6
            z.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); z.fillMode = .backwards; z.beginTime = born
            g.add(z, forKey: "push")
        }
    }

    /// The word repeated across the screen, one tile in colour.
    private func buildTiles(_ g: CALayer) {
        let rowsN = 7, pitch = u * 0.15, cx = area.width / 2, cy = area.height / 2
        let noted = last.map { !$0.5.isEmpty || !$0.6.isEmpty } ?? false  // a translation takes the row under the word
        let focus = [3, 5, 2, 4][phraseIndex], fx = cx + area.width * [0, -0.2, 0.18, -0.1][phraseIndex], fy = cy + CGFloat(focus - rowsN / 2) * pitch
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let box = CALayer(); box.frame = g.bounds
            g.addSublayer(box); window(box, s, e)
            let size = fit(words[i], u * 0.1, maxW: area.width * 0.4)
            let unit = measure(words[i], size) + measure("   ", size)
            let cnt = max(3, Int(ceil(area.width * 1.25 / unit)))
            let rowText = Array(repeating: words[i], count: cnt).joined(separator: "   ")
            for r in 0..<rowsN where r != focus && !(noted && r == focus - 1) {
                let t = txt(rowText, size, ink.withAlphaComponent(mode == .wallpaper ? 0.35 : 0.22))
                t.l.name = "bleed"
                place(t, cx + (r % 2 == 0 ? unit / 2 : 0), cy + CGFloat(r - rowsN / 2) * pitch, in: box)
                slide(t.l, "position.x", from: (r % 2 == 0 ? -1 : 1) * area.width * 0.08, at: s, dur: min(3, max(0.3, e - s)))
            }
            let cs = fit(words[i], u * 0.2, maxW: area.width * 0.6)
            let big = txt(words[i], cs, .white)
            let chip = CALayer()
            chip.backgroundColor = accent.cgColor; chip.cornerRadius = cs * 0.2
            chip.bounds = CGRect(x: 0, y: 0, width: big.w + cs * 0.5, height: big.h * 0.95)
            chip.position = CGPoint(x: fx, y: fy)
            box.addSublayer(chip)
            place(big, fx, fy, in: box)
            spring(chip, "transform.scale", from: 0.5, to: 1, at: s, damping: 11, stiffness: 300)
            spring(big.l, "transform.scale", from: 0.5, to: 1, at: s, damping: 11, stiffness: 300)
        }
    }

    /// Each word in its own colour with a soft glow, easing in gently.
    private func buildPop(_ g: CALayer) {
        let cols = palette + popBase
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let col = lighter(cols[i % cols.count])
            let t = txt(words[i], fit(words[i], u * 0.34, maxW: area.width * 0.9), col)
            t.l.shadowColor = col.cgColor; t.l.shadowOpacity = 0.55; t.l.shadowRadius = u * 0.03; t.l.shadowOffset = .zero
            place(t, area.width / 2, area.height * 0.55, in: g); window(t.l, s, e)
            spring(t.l, "transform.scale", from: 1.3, to: 1, at: s, damping: 12, stiffness: 280)
        }
    }

    /// Outlined tube lettering with a glow that flickers on.
    private func buildNeon(_ g: CALayer) {
        let cx = area.width / 2, cy = u * 0.5
        let bar = CAShapeLayer()
        let bw = area.width * 0.45
        bar.path = CGPath(roundedRect: CGRect(x: -bw / 2, y: -u * 0.006, width: bw, height: u * 0.012), cornerWidth: u * 0.006, cornerHeight: u * 0.006, transform: nil)
        bar.fillColor = nil; bar.strokeColor = accent.cgColor; bar.lineWidth = u * 0.006
        bar.position = CGPoint(x: cx, y: u * 0.3)
        bar.shadowColor = accent.cgColor; bar.shadowOpacity = 1; bar.shadowRadius = u * 0.03; bar.shadowOffset = .zero
        g.addSublayer(bar); pulseTargets.append(bar)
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
        if !lively {
            let f = flowFit(u * 0.135, maxW: area.width * 0.83, maxH: u * 0.5, lineK: 1.22)
            let points = flowSpots(f, centerX: area.midX - area.minX, centerY: u * 0.55)
            for i in words.indices {
                sungWord(g, i, size: f.size, at: points[i], dim: 0.5, tint: karaoke ? lighter(accent) : ink)
            }
            return
        }
        let size = u * 0.20, gap = size * 0.28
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
            if lively {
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
        if lively && words.count > 1 {
            let a = CAKeyframeAnimation(keyPath: "position.x")
            a.values = vals; a.keyTimes = times.map { NSNumber(value: $0) }; a.calculationMode = .linear
            a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: vals.count - 1)
            a.duration = total; a.beginTime = born; a.fillMode = .backwards
            row.add(a, forKey: "scroll")
        }
        if !next.isEmpty {
            let t = txt(next, fit(next, u * 0.12, maxW: area.width * 0.9, weight: .bold), ink.withAlphaComponent(0.25), weight: .bold)
            place(t, area.width / 2, u * 0.24, in: g)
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
        g.addSublayer(rays); pulseTargets.append(rays)
        if lively {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.isAdditive = true; spin.fromValue = 0; spin.toValue = 0.6; spin.duration = 60; spin.beginTime = born; spin.fillMode = .backwards
            rays.add(spin, forKey: "spin")
        }
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i), dur = max(e - s, 0.05)
            if lively {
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
            if lively {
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

    /// Text filled with the album cover (or the accent colour when there is none): the picture is masked by the glyphs.
    private func cut(_ str: String, _ size: CGFloat, y: CGFloat) -> CALayer {
        let t = txt(str, size, .white)
        let fill: CALayer
        if let cover {
            fill = CALayer()
            fill.contents = cover; fill.contentsGravity = .resizeAspectFill
            fill.contentsRect = CGRect(x: CGFloat.random(in: 0...0.35), y: CGFloat.random(in: 0...0.35), width: 0.65, height: 0.65)
        } else {
            let plain = CALayer()  // no album art: plain accent colour, not a made-up picture
            plain.backgroundColor = accent.cgColor
            fill = plain
        }
        fill.bounds = t.l.bounds
        fill.position = CGPoint(x: area.width / 2, y: y)
        t.l.position = CGPoint(x: fill.bounds.midX, y: fill.bounds.midY)
        fill.mask = t.l
        return fill
    }

    /// Like the giant letters, filled with the album cover; long or fast words are shown whole.
    private func buildCutout(_ g: CALayer) {
        for i in words.indices where !done(i) {
            let s = start(i), e = end(i)
            let idx = spellable(i)
            let m = idx.count
            let sp = m > 0 ? spoken(i, chars: m) / Double(m) : 0
            if m == 0 || m > 6 || sp < 0.09 {
                let w = cut(words[i], fit(words[i], u * 0.55, maxW: area.width * 0.88), y: u * 0.52)
                g.addSublayer(w); window(w, s, e)
                spring(w, "transform.scale", from: 0.7, to: 1, at: s, damping: 11, stiffness: 320)
                continue
            }
            let all = Array(words[i])
            let sz = fit(words[i], u * 0.1, maxW: area.width * 0.8, weight: .bold)
            for (j, k) in idx.enumerated() {
                let ls = s + Double(j) * sp, le = j == m - 1 ? e : ls + sp
                let big = cut(String(all[k]), u * 0.7, y: u * 0.6)
                g.addSublayer(big); window(big, ls, le)
                spring(big, "transform.scale", from: 0.55, to: 1, at: ls, damping: 11, stiffness: 320)
                let small = txtLit(words[i], sz, lit: .white, dim: NSColor.white.withAlphaComponent(0.3), upto: j == m - 1 ? all.count : k + 1)
                place(small, area.width / 2, u * 0.24, in: g); window(small.l, ls, le)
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
        let cols = palette + popBase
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
        let m = u * 0.025, page = CGRect(x: insets.left + m, y: insets.bottom + m, width: area.width - insets.left - insets.right - 2 * m, height: area.height - insets.top - insets.bottom - 2 * m)
        let b = CAShapeLayer()
        b.path = CGPath(rect: page, transform: nil)
        b.fillColor = nil; b.strokeColor = NSColor.white.withAlphaComponent(mode == .wallpaper ? 0.8 : 0.45).cgColor; b.lineWidth = u * 0.014
        hud.addSublayer(b)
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
        bub.name = "ornament"; bub.bounds = CGRect(x: -bw / 2, y: -bh / 2, width: bw, height: bh)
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
            box.backgroundColor = tone(srgbRed: 1, green: 0.97, blue: 0.7, alpha: 1).cgColor
            box.borderColor = NSColor.black.cgColor; box.borderWidth = u * 0.008
            box.bounds = CGRect(x: 0, y: 0, width: t.w + size, height: t.h + size * 0.4)
            box.anchorPoint = CGPoint(x: 0, y: 0)
            box.position = CGPoint(x: page.minX + u * 0.03, y: page.minY + u * 0.03)
            box.name = "next"
            hud.addSublayer(box)
            place(t, box.bounds.width / 2, box.bounds.height / 2, in: box)
            hudPad.bottom = box.bounds.height + tail * 0.6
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
        if lively {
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

    // MARK: code editor

    /// What a stretch of code is, which decides its colour.
    enum CodeInk { case keyword, name, call, string, plain }
    /// `word` is the lyric word it shows; the rest is the code around the words.
    struct CodePiece: Equatable { var s: String, ink: CodeInk, word: Int? = nil, gap = false }

    /// A lyric line written as code: its first words become a name in camel case, the others a string, broken into rows of about `cols`
    /// characters. The same line always comes out the same, so it can be drawn again as history.
    static func codeRows(_ line: String, cols: Int) -> [[CodePiece]] {
        let toks = lyricTokens(line), n = toks.count
        let form = line.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 3 }
        let bare = toks.map { $0.text.filter { $0.isLetter || $0.isNumber } }
        var k = 0, used = 0
        if bare.first?.first?.isLetter == true {  // a name cannot start with a digit
            let whole = n <= 4 && bare.reduce(0) { $0 + $1.count } <= 18
            while k < (whole ? n : min(4, n - 1)), !bare[k].isEmpty, k == 0 || whole || used + bare[k].count <= 14 { used += bare[k].count; k += 1 }
        }
        let name = (0..<k).map { i in CodePiece(s: i == 0 ? bare[i].lowercased() : bare[i].prefix(1).uppercased() + bare[i].dropFirst().lowercased(), ink: form == 1 ? .call : .name, word: i) }
        func word(_ s: String, _ ink: CodeInk) -> CodePiece { CodePiece(s: s, ink: ink, word: nil) }
        let object = [word("song", .name), word(".", .plain)]
        if k == n, n > 0 {
            switch form {
            case 0: return [[word("const ", .keyword)] + name + [word(" = ", .plain), word("true", .keyword), word(";", .plain)]]
            case 1: return [object + name + [word("();", .plain)]]
            default: return [[word("await ", .keyword)] + name + [word("();", .plain)]]
            }
        }
        var rows: [[CodePiece]]
        switch k == 0 ? 3 : form {
        case 0: rows = [[word("const ", .keyword)] + name + [word(" =", .plain)]]
        case 1: rows = [object + name + [word("(", .plain)]]
        case 2: rows = [[word("const ", .keyword)] + name + [word(" = () ", .plain), word("=>", .keyword)]]
        default: rows = [object + [word("sing", .call), word("(", .plain)]]
        }
        var row = [word("  \"", .string)], width = 3
        for i in k..<n {
            let s = toks[i].text.replacingOccurrences(of: "\"", with: "'"), w = s.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2E7F ? 2 : 1) }
            if width > 3, width + w + 4 > cols { rows.append(row + [word("\"", .string), word(" +", .plain)]); row = [word("  \"", .string)]; width = 3 }
            row.append(CodePiece(s: s, ink: .string, word: i, gap: width > 3 && toks[i].space)); width += w + 1
        }
        rows.append(row + [word("\"", .string), word(k == 0 || form == 1 ? ");" : ";", .plain)])
        return rows
    }
    /// What the suggestion list calls a line.
    private static func codeName(_ line: String) -> String {
        let s = codeRows(line, cols: 99).first?.filter { $0.word != nil }.map(\.s).joined() ?? ""
        return s.count > 20 ? s.prefix(19) + "…" : s
    }

    private func codeColor(_ ink: CodeInk) -> NSColor {
        switch ink {
        case .keyword: return tone(srgbRed: 1, green: 0.5, blue: 0.46, alpha: 1)
        case .name: return tone(srgbRed: 0.48, green: 0.77, blue: 1, alpha: 1)
        case .call: return tone(srgbRed: 0.83, green: 0.68, blue: 1, alpha: 1)
        case .string: return tone(srgbRed: 1, green: 0.67, blue: 0.32, alpha: 1)
        case .plain: return NSColor(srgbRed: 0.86, green: 0.88, blue: 0.92, alpha: 1)
        }
    }
    /// Code type with its glow (or, over the wallpaper, a dark edge) painted in: nothing has to be blurred while the camera moves.
    private func codeText(_ s: String, _ size: CGFloat, _ color: NSColor, weight: NSFont.Weight = .medium, glow: NSColor? = nil) -> NSMutableAttributedString {
        let a = NSMutableAttributedString(string: s, attributes: [.font: font(size, weight, false, true), .foregroundColor: color])
        guard glow != nil || mode == .wallpaper else { return a }
        let sh = NSShadow(); sh.shadowOffset = .zero
        sh.shadowBlurRadius = size * (glow == nil ? 0.14 : 0.34) * scale; sh.shadowColor = glow ?? NSColor.black.withAlphaComponent(0.6)
        a.addAttribute(.shadow, value: sh, range: NSRange(location: 0, length: a.length))
        return a
    }
    /// Puts type with its left edge at `x` and its middle at `y`; `bleed` marks what is not part of the lyric and may leave the screen.
    @discardableResult private func put(_ a: NSAttributedString, _ x: CGFloat, _ y: CGFloat, in g: CALayer, bleed: Bool = true) -> LyricText {
        let b = a.boundingRect(with: CGSize(width: 10_000, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).size
        let l = LyricText(a, box: CGRect(x: x, y: y - ceil(b.height) / 2, width: ceil(b.width) + 2, height: ceil(b.height)), scale: scale * 1.2)  // the camera comes close
        if bleed { l.name = "bleed" }
        g.addSublayer(l)
        return l
    }
    /// Sets `path` at each of these moments (seconds of the line, in order). A moment that is over counts as where it starts.
    private func steps(_ l: CALayer, _ path: String, _ events: [(t: Double, v: Any)], smooth: Bool = false) {
        guard let first = events.first, let last = events.last, last.t > 0 else { return }
        let ahead = [(t: 0.0, v: events.last { $0.t <= 0 }?.v ?? first.v)] + events.filter { $0.t > 0 }, total = last.t + 0.05
        let a = CAKeyframeAnimation(keyPath: path)
        a.values = ahead.map(\.v) + (smooth ? [last.v] : [])
        a.keyTimes = (ahead.map { $0.t / total } + [1]).map { NSNumber(value: $0) }
        a.calculationMode = smooth ? .linear : .discrete; a.duration = total; a.beginTime = born; a.fillMode = .backwards
        l.add(a, forKey: "steps." + path)
    }

    /// The song is a file in a code editor and the line is typed into it: glowing letters, sparks at the cursor, a list of suggestions that
    /// knows the next line, a log of the words below. The camera (`film`) comes close, follows the cursor and backs off at the end.
    private func buildCode(_ g: CALayer, _ history: [String], _ next: String) {
        let size = min(u * 0.062, area.width * 0.05), lh = size * 1.55, cw = codeText("M", size, .white).size().width
        let x0 = area.width * 0.2, y0 = u * 0.52, cols = max(14, Int(area.width * 0.66 / cw))
        let cur = (last?.2 ?? words.joined(separator: " ")), rows = Self.codeRows(cur, cols: cols)
        let over = mode == .wallpaper, read = last.map { !$0.5.isEmpty || !$0.6.isEmpty } ?? false, file = (LyricStage.title.isEmpty ? "song" : String(LyricStage.title.prefix(16))) + ".ts"
        let gray = over ? NSColor.white.withAlphaComponent(0.8) : NSColor(srgbRed: 0.62, green: 0.66, blue: 0.72, alpha: 0.6), small = size * 0.36
        func rowY(_ r: Int) -> CGFloat { y0 - lh * CGFloat(r) }
        let endY = rowY(rows.count - 1), listH = size * 3.5, logTop = min(u * 0.2, endY - lh * 0.7 - listH - size * 0.4), top = u * 1.0

        // the window
        let room = CALayer(); room.name = "bleed"; g.addSublayer(room)
        let sheet = CGRect(x: -area.width * 0.03, y: logTop - size * 3.6, width: area.width * 1.06, height: top + size * 1.1 - (logTop - size * 3.6))
        if !over {
            let back = panel(sheet, tone(srgbRed: 0.066, green: 0.07, blue: 0.08, alpha: 1), radius: size * 0.25, in: room)
            back.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor; back.borderWidth = 1
            _ = panel(CGRect(x: sheet.minX, y: top, width: sheet.width, height: size * 1.1), NSColor.white.withAlphaComponent(0.035), radius: 0, in: room)
            if !read { _ = panel(CGRect(x: x0 - size * 2.2, y: logTop + size * 0.45, width: sheet.maxX - x0 + size * 2.2, height: 1), NSColor.white.withAlphaComponent(0.08), radius: 0, in: room) }
        }
        let tabs = codeText("TS ", small, codeColor(.name)); tabs.append(codeText(file, small, .white)); tabs.append(codeText("      TS archive.ts      ≡ lyrics.txt", small, gray))
        put(tabs, x0 - size * 1.4, top + size * 0.55, in: room)
        put(codeText("src  ›  songs  ›  \(file)  ›  \(Self.codeName(cur))", small * 0.9, gray), x0 - size * 1.4, top - size * 0.35, in: room)
        let side = ["▾ src", "  ▾ songs", "      " + file, "      archive.ts", "  ▸ covers", "  ▸ moods", "lyrics.txt", "player.json"]
        for (i, s) in side.enumerated() { put(codeText(s, small * 0.9, gray), sheet.minX + size * 0.4, top - size * (0.35 + 0.52 * CGFloat(i)), in: room) }
        let map = CAShapeLayer(), bars = CGMutablePath()  // the file seen from far away, at the right
        for (i, l) in (history.suffix(14) + [cur]).enumerated() { bars.addRect(CGRect(x: CGFloat(i % 2) * size * 0.12, y: -CGFloat(i) * size * 0.16, width: min(CGFloat(l.count), 34) * size * 0.032, height: size * 0.07)) }
        map.path = bars; map.fillColor = codeColor(.string).withAlphaComponent(0.45).cgColor; map.position = CGPoint(x: sheet.maxX - size * 1.5, y: top - size * 0.4)
        room.addSublayer(map)

        // the file: what was sung stands above, and everything moves up when a line is added
        let doc = CALayer(); doc.frame = g.bounds; g.addSublayer(doc)
        let past = CALayer(); past.name = "bleed"; past.frame = doc.bounds; doc.addSublayer(past)
        var above: [[CodePiece]] = history.isEmpty
            ? [[CodePiece(s: "import ", ink: .keyword), CodePiece(s: "* ", ink: .plain), CodePiece(s: "as ", ink: .keyword), CodePiece(s: "song ", ink: .name), CodePiece(s: "from ", ink: .keyword), CodePiece(s: "\"./archive\"", ink: .string), CodePiece(s: ";", ink: .plain)], []] : []
        for l in history.suffix(4) { above += Self.codeRows(l, cols: cols) + [[]] }
        let before = history.reduce(2) { $0 + Self.codeRows($1, cols: cols).count + 1 }
        for r in 1...max(1, Int((top - size * 1.0 - y0) / lh)) where r <= above.count {
            let row = NSMutableAttributedString(), fade = 0.62 - 0.07 * CGFloat(r)
            for p in above[above.count - r] { row.append(codeText((p.gap ? " " : "") + p.s, size, codeColor(p.ink).withAlphaComponent(over ? min(1, fade + 0.25) : fade))) }
            if row.length > 0 { put(row, x0, rowY(-r), in: past) }
        }
        for r in -4..<(rows.count + 1) where before + r > 0 && rowY(r) < top - size { put(codeText("\(before + r)", small, r >= 0 && r < rows.count ? .white : gray), x0 - size * 1.4, rowY(r), in: past) }
        if let l = history.last, lastLook == .code, !quiet, !reduce, line != nil {
            let a = CABasicAnimation(keyPath: "position.y"); a.isAdditive = true; a.fromValue = -lh * CGFloat(Self.codeRows(l, cols: cols).count + 1); a.toValue = 0
            a.duration = 0.34 / rate; a.beginTime = born; a.fillMode = .backwards; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            doc.add(a, forKey: "scroll")
        }

        // the line itself
        func began(_ i: Int) -> Double { d[i] - 0.05 }
        var caret: [(t: Double, p: CGPoint)] = [], strips: [CALayer] = []
        let marks = CALayer(); marks.name = "bleed"; marks.frame = doc.bounds; doc.insertSublayer(marks, below: past)
        let bar = panel(CGRect(x: x0 - size * 2, y: 0, width: sheet.maxX - x0 + size * 2, height: lh), (over ? NSColor.black : codeColor(.name)).withAlphaComponent(over ? 0.34 : 0.07), radius: 0, in: marks)
        bar.position.y = endY
        var barAt: [(t: Double, v: Any)] = [], clock = -1.0
        for (r, row) in rows.enumerated() {
            let y = rowY(r), opens = max(clock, row.compactMap(\.word).first.map { began($0) - 0.16 } ?? clock)
            var x = x0
            let strip = panel(CGRect(x: x0 - size * 0.1, y: y - size * 0.72, width: 0, height: size * 1.44), (codeColor(row.first { $0.word != nil }?.ink ?? .name).blended(withFraction: over ? 0.8 : 0, of: .black) ?? .black).withAlphaComponent(over ? 0.5 : 0.17), radius: size * 0.1, in: marks)
            var grows: [(t: Double, v: Any)] = [(opens, 0.0)]
            barAt.append((opens, y)); caret.append((opens, CGPoint(x: x, y: y))); clock = opens
            for p in row {
                if p.gap { x += cw }
                let c = codeColor(p.ink), a = codeText(p.s, size, p.word == nil ? c : lighter(c), weight: p.word == nil ? .medium : .bold, glow: p.word == nil ? nil : c.withAlphaComponent(0.9))
                let w = a.size().width, l = put(a, x, y, in: doc, bleed: p.s.allSatisfy { $0 == " " })
                if let i = p.word {
                    let n = p.s.count, s = max(clock, began(i)), e = i < words.count - 1 ? max(began(i + 1), s + 0.08) : max(d[words.count], s + 0.4), each = min(e - s, 0.12 + 0.11 * Double(n)) / Double(n)
                    let chars = CTLineCreateWithAttributedString(a)
                    var types: [(t: Double, v: Any)] = [(s - 0.001, 0.0)], utf = 0, reach: CGFloat = 0
                    for (k, ch) in p.s.enumerated() {
                        utf += String(ch).utf16.count
                        let edge = k == n - 1 ? w : CTLineGetOffsetForStringIndex(chars, utf, nil), t = s + Double(k) * each
                        reach = edge > reach && edge < w ? edge : max(reach, w * CGFloat(k + 1) / CGFloat(n))  // right to left script has no edge that grows
                        types.append((t, k == n - 1 ? l.bounds.width : l.room + reach)); grows.append((t, x - x0 + reach + size * 0.2)); caret.append((t, CGPoint(x: x + reach, y: y)))
                    }
                    clock = s + Double(n - 1) * each + 0.03
                    if clock > 0 {
                        let mask = CALayer(); mask.backgroundColor = NSColor.black.cgColor; mask.anchorPoint = CGPoint(x: 0, y: 0.5)
                        mask.bounds = l.bounds; mask.position = CGPoint(x: l.bounds.minX, y: l.bounds.midY)
                        l.mask = mask; steps(mask, "bounds.size.width", types)
                    }
                } else {
                    appear(l, clock); clock += 0.03
                    grows.append((clock, x - x0 + w + size * 0.2)); caret.append((clock, CGPoint(x: x + w, y: y)))
                }
                x += w
            }
            strip.anchorPoint = CGPoint(x: 0, y: 0.5); strip.position.x = x0 - size * 0.1; strip.bounds.size.width = x - x0 + size * 0.2
            steps(strip, "bounds.size.width", grows); strips.append(strip)
            if !over, r < rows.count - 1 { strip.opacity = 0.35; steps(strip, "opacity", [(opens, 1.0), (clock + 0.1, 0.35)]) }  // the row being typed is the bright one
        }
        steps(bar, "position.y", barAt)
        typed = caret

        // the cursor, with sparks while it types
        let hand = CALayer(); hand.name = "bleed"; hand.position = caret[caret.count - 1].p; doc.addSublayer(hand)
        steps(hand, "position", caret.map { ($0.t, NSValue(point: $0.p)) })
        let glow = CAGradientLayer(), tint = lighter(accent)
        glow.type = .radial; glow.startPoint = CGPoint(x: 0.5, y: 0.5); glow.endPoint = CGPoint(x: 1, y: 1)
        glow.colors = [tint.withAlphaComponent(0.5).cgColor, tint.withAlphaComponent(0.12).cgColor, tint.withAlphaComponent(0).cgColor]; glow.locations = [0, 0.4, 1]
        glow.bounds = CGRect(x: 0, y: 0, width: size * 2.6, height: size * 2.6); glow.opacity = 0; hand.addSublayer(glow)
        let stick = panel(CGRect(x: size * 0.1, y: -size * 0.6, width: max(2, size * 0.07), height: size * 1.2), .white, radius: 0, in: hand)
        if lively {
            let b = CAKeyframeAnimation(keyPath: "opacity"); b.values = [1.0, 0.0]; b.keyTimes = [0, 0.5, 1]; b.calculationMode = .discrete; b.duration = 1; b.beginTime = born + max(0, clock) + 0.4; b.repeatCount = .infinity
            stick.add(b, forKey: "blink")
        }
        if !reduce, clock > 0 {
            window(glow, max(0, caret[0].t), clock)
            for i in 0..<18 {
                let s = CALayer(), across = size * CGFloat.random(in: 0.04...0.15), long = Double.random(in: 0.3...0.6)
                s.bounds = CGRect(x: 0, y: 0, width: across, height: across); s.cornerRadius = across / 2; s.backgroundColor = (i % 3 == 0 ? .white : tint).cgColor; s.opacity = 0
                let fly = CABasicAnimation(keyPath: "position"), dim = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
                fly.fromValue = NSValue(point: CGPoint(x: 0, y: CGFloat.random(in: -0.3...0.3) * size)); fly.toValue = NSValue(point: CGPoint(x: CGFloat.random(in: -1.3...0.5) * size, y: CGFloat.random(in: -0.8...0.8) * size))
                dim.fromValue = 1; dim.toValue = 0; both.animations = [fly, dim]; both.duration = long
                both.beginTime = born + max(0, caret[0].t) + Double(i) * 0.03; both.repeatCount = Float(max(1, (clock - max(0, caret[0].t)) / long))
                s.add(both, forKey: "spark"); hand.addSublayer(s)
            }
        }

        // suggestions: this line, the next one, and two that were sung
        var names: [String] = []
        for l in [cur, next] + history.suffix(6).reversed() { let n = Self.codeName(l); if !n.isEmpty, !names.contains(n), names.count < 3 { names.append(n) } }
        if names.isEmpty { names = ["sing"] }
        let tiny = size * 0.48, step = size * 0.78, items = names.map { n -> NSMutableAttributedString in let a = codeText("ƒ ", tiny, codeColor(.call)); a.append(codeText(n, tiny, .white)); return a }
        let wide = (items.map { $0.size().width }.max() ?? 0) + size * 3.2, list = CALayer(), high = step * CGFloat(names.count) + size * 0.75
        list.name = "ornament"; list.bounds = CGRect(x: 0, y: 0, width: wide, height: high); list.anchorPoint = CGPoint(x: 0, y: 1); list.cornerRadius = size * 0.08
        list.backgroundColor = tone(srgbRed: 0.09, green: 0.11, blue: 0.145, alpha: 0.97).cgColor; list.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor; list.borderWidth = 1
        func itemY(_ i: Int) -> CGFloat { high - step * (CGFloat(i) + 0.5) }
        let pick = panel(CGRect(x: 1, y: itemY(0) - step / 2, width: wide - 2, height: step), codeColor(.name).withAlphaComponent(0.26), radius: 0, in: list)
        for (i, a) in items.enumerated() {
            put(a, size * 0.25, itemY(i), in: list, bleed: false)
            let kind = codeText("function", tiny * 0.72, gray); put(kind, wide - size * 0.25 - kind.size().width, itemY(i), in: list, bleed: false)
        }
        let foot = codeText("(function) \(names[0])(…)", tiny * 0.72, gray); put(foot, size * 0.25, size * 0.37, in: list, bleed: false)
        if foot.size().width > wide - size * 0.5 { list.sublayers?.last?.removeFromSuperlayer() }
        if !next.isEmpty, names.count > 1, names[1] == Self.codeName(next) { pick.position.y = itemY(1); steps(pick, "position.y", [(0, itemY(0)), (max(0.01, clock + 0.15), itemY(1))]) }  // sung: on to the next
        func beside(_ p: CGPoint) -> CGPoint { CGPoint(x: min(p.x + size * 0.35, max(x0, area.width * 0.97 - wide)), y: p.y - size * 0.85) }
        list.position = beside(caret[caret.count - 1].p)
        steps(list, "position", caret.map { ($0.t, NSValue(point: beside($0.p))) }, smooth: true)
        if !quiet { appear(list, max(0, caret[0].t) + 0.12) }
        doc.addSublayer(list)

        // the log under the file: a request for every word. A reading or a translation takes its place
        defer { g.position.x += (area.width * 0.5 - (x0 + max(strips.map(\.bounds.width).max() ?? 0, list.position.x + wide - x0) / 2)) * 0.8 }  // short lines come to the middle
        guard !read else { return }
        put(codeText("Terminal    Problems    Output    Debug Console    Ports", small * 0.9, gray), x0 - size * 1.4, logTop, in: room)
        put(codeText("driftlight $ npm run dev", small * 0.9, gray), x0 - size * 1.4, logTop - size * 0.6, in: room)
        let log = CALayer(), roll = CALayer(), lines = 3, each = size * 0.52
        log.masksToBounds = true; log.frame = CGRect(x: x0 - size * 1.6, y: logTop - size * 0.9 - each * CGFloat(lines), width: area.width * 0.6, height: each * CGFloat(lines)); room.addSublayer(log)
        roll.frame = log.bounds; log.addSublayer(roll)
        var rolls: [(t: Double, v: Any)] = [(-1, log.bounds.midY)]
        for (i, w) in words.enumerated() {
            let t = began(i) + 0.05, a = codeText("GET ", small * 0.9, codeColor(.name).withAlphaComponent(0.8))
            a.append(codeText("/api/lyrics/\(history.count + 1)?word=\(w.lowercased())  200  \(5 + (w.count * 7) % 13)ms", small * 0.9, gray))
            appear(put(a, size * 0.2, log.bounds.height - each * (CGFloat(i) + 0.5), in: roll), t)
            if i >= lines { rolls.append((t, log.bounds.midY + each * CGFloat(i - lines + 1))) }
        }
        roll.position.y = rolls[rolls.count - 1].v as? CGFloat ?? log.bounds.midY
        steps(roll, "position.y", rolls)
    }

    /// Where the camera shows the cursor through the line, for the check: every moment's place on the screen.
    func cursorOnScreen() -> [CGPoint] {
        guard let g = board, let both = g.animation(forKey: "camera") as? CAAnimationGroup, let all = both.animations as? [CAKeyframeAnimation], all.count == 2,
              let turns = all[0].values as? [NSValue], let spots = all[1].values as? [NSValue] else { return [] }
        return turns.indices.map { i in
            let t = Double(i) / Double(max(1, turns.count - 1)) * both.duration, m = turns[i].caTransform3DValue, o = spots[i].pointValue, p = typed.last { $0.t <= t }?.p ?? typed[0].p
            let v = CGPoint(x: p.x - g.bounds.midX, y: p.y - g.bounds.midY)
            return CGPoint(x: o.x + m.m11 * v.x + m.m21 * v.y, y: o.y + m.m12 * v.x + m.m22 * v.y)
        }
    }

    private struct Pose { var t: CATransform3D, p: CGPoint }
    private weak var board: CALayer?   // the editor of the line on screen
    private var typed: [(t: Double, p: CGPoint)] = [], cameraFrom: Pose?
    /// Stops the camera of the line that is leaving, and says where it stood.
    private func freezeCamera() -> Pose? {
        guard lastLook == .code, line != nil, let b = board else { return nil }
        let now = b.presentation() ?? b, pose = Pose(t: now.transform, p: now.position)
        b.transform = pose.t; b.position = pose.p; b.removeAnimation(forKey: "camera")
        return pose
    }
    /// The editor's camera: from where it was to close by the cursor, along with it, and back to rest once the line is typed. At rest the
    /// whole line stands inside the screen. `landed`: the words fly over from another screen until then, so the camera waits for them.
    func film(landed: CFTimeInterval? = nil) {
        guard let g = board, curLook == .code, !hitting, !reduce, let end = typed.last?.t, end > 0 else { return }
        let rest = Pose(t: g.transform, p: g.position), c = CGPoint(x: g.bounds.midX, y: g.bounds.midY)
        let wait = max(0, (landed ?? born) - born), far = end + 0.3, fps = 30.0, count = Int(min(far + 1.6, 40) * fps)
        guard wait < far else { g.removeAnimation(forKey: "camera"); return }
        let read = g.sublayers?.contains { $0.name == "readings" } == true  // a wide translation has to stay on the screen
        let close: CGFloat = calm ? 1.1 : read ? 1.15 : 1.5, pull: CGFloat = calm || read ? 0.3 : 0.8, aim = CGPoint(x: area.width * 0.55, y: u * 0.5)
        func cursor(_ t: Double) -> CGPoint {  // seen from the middle of the editor
            let p = typed.last { $0.t <= t }?.p ?? typed[0].p, v = CGPoint(x: p.x - c.x, y: p.y - c.y)
            return CGPoint(x: rest.t.m11 * v.x + rest.t.m21 * v.y, y: rest.t.m12 * v.x + rest.t.m22 * v.y)
        }
        func at(_ t: Double) -> (z: CGFloat, x: CGFloat, y: CGFloat) {  // where it wants to be
            guard t >= wait, t < far else { return (1, 0, 0) }
            let q = cursor(t + 0.2)  // a little ahead: the way back to a new row is long
            let seen = CGPoint(x: rest.p.x + q.x, y: rest.p.y + q.y), to = CGPoint(x: seen.x + (aim.x - seen.x) * pull, y: seen.y + (aim.y - seen.y) * pull)
            return (close, to.x - close * q.x - rest.p.x, to.y - close * q.y - rest.p.y)
        }
        var s: (z: CGFloat, x: CGFloat, y: CGFloat) = quiet && landed == nil ? at(0) : (1, 0, 0), way: [(z: CGFloat, x: CGFloat, y: CGFloat)] = [], poses: [NSValue] = [], spots: [NSValue] = []
        let from = landed == nil ? cameraFrom : nil
        var mid = s  // smoothed twice, so it neither starts nor stops with a jerk
        for i in 0...count {
            let t = Double(i) / fps, w = at(t), k = CGFloat(1 - exp(-1 / fps / (t < far ? 0.14 : 0.22)))
            mid = (mid.z + (w.z - mid.z) * k, mid.x + (w.x - mid.x) * k, mid.y + (w.y - mid.y) * k)
            s = (s.z + (mid.z - s.z) * k, s.x + (mid.x - s.x) * k, s.y + (mid.y - s.y) * k)
            way.append(i == count ? (1, 0, 0) : s)
        }
        // At rest the cursor is always on the screen, and it moves in a straight line between there and where the camera is now: so there is
        // a share of the way that keeps it in. The least of the moments around, then their average, is smooth and never more than that share.
        let edge = CGPoint(x: area.width * 0.05, y: u * 0.05), near = 9
        let share = way.indices.map { i -> CGFloat in
            let q = cursor(Double(i) / fps), s = way[i]
            func most(_ from: CGFloat, _ to: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { to > high ? max(0, (high - from) / (to - from)) : to < low ? max(0, (low - from) / (to - from)) : 1 }
            return min(1, most(rest.p.x + q.x, rest.p.x + s.x + s.z * q.x, edge.x, area.width - edge.x), most(rest.p.y + q.y, rest.p.y + s.y + s.z * q.y, edge.y, u - edge.y))
        }
        func around<T>(_ a: [T], _ i: Int) -> ArraySlice<T> { a[max(0, i - near)...min(a.count - 1, i + near)] }
        let least = share.indices.map { around(share, $0).min() ?? 1 }
        for i in way.indices {
            let t = Double(i) / fps, some = around(least, i), f = some.reduce(0, +) / CGFloat(some.count)
            let s = (z: 1 + (way[i].z - 1) * f, x: way[i].x * f, y: way[i].y * f)
            var m = CATransform3DConcat(rest.t, CATransform3DMakeScale(s.z, s.z, 1)), p = CGPoint(x: rest.p.x + s.x, y: rest.p.y + s.y)
            if let from, t < 0.8 {
                let x = CGFloat(1 - t / 0.8), old = x * x * (3 - 2 * x)
                func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * old }
                m.m11 = mix(m.m11, from.t.m11); m.m12 = mix(m.m12, from.t.m12); m.m21 = mix(m.m21, from.t.m21); m.m22 = mix(m.m22, from.t.m22)
                p = CGPoint(x: mix(p.x, from.p.x), y: mix(p.y, from.p.y))
            }
            poses.append(NSValue(caTransform3D: m)); spots.append(NSValue(point: p))
        }
        let turn = CAKeyframeAnimation(keyPath: "transform"), go = CAKeyframeAnimation(keyPath: "position"), both = CAAnimationGroup()
        turn.values = poses; go.values = spots; both.animations = [turn, go]; both.duration = Double(count) / fps; both.beginTime = born; both.fillMode = .backwards
        for a in [turn, go] { a.duration = both.duration }
        g.add(both, forKey: "camera")
    }

    /// A translucent bar for quiet parts: the line in dim text that brightens word by word.
    private func buildSubtitle(_ g: CALayer) {
        let f = flowFit(u * 0.073, maxW: area.width * 0.9, maxH: u * 0.33, weight: .semibold, lineK: 1.15)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: area.height * 0.29)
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

    /// Apple Music style: the current line large with words lighting up, earlier lines blurred and dim above, the next below,
    /// all on a frosted panel over drifting colour blobs.
    private func buildGlass(_ g: CALayer, _ history: [String], _ next: String) {
        let panelW = area.width * 0.81, panelH = u * 0.72
        let panel = CALayer()
        panel.bounds = CGRect(x: 0, y: 0, width: panelW, height: panelH)
        panel.position = CGPoint(x: area.width / 2, y: u * 0.5)
        panel.name = "ornament"; panel.cornerRadius = u * 0.06
        panel.backgroundColor = (mode == .wallpaper ? NSColor.black.withAlphaComponent(0.17) : NSColor.white.withAlphaComponent(0.075)).cgColor
        panel.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor; panel.borderWidth = 1
        if let blur = CIFilter(name: "CIGaussianBlur") { blur.setValue(u * 0.03, forKey: kCIInputRadiusKey); panel.backgroundFilters = [blur] }
        g.addSublayer(panel)
        let f = flowFit(u * 0.12, maxW: panelW * 0.84, maxH: u * 0.4, weight: .bold, lineK: 1.12)
        let cy = u * 0.5
        let spots = flowSpots(f, centerX: area.width / 2, centerY: cy)
        for i in words.indices {
            let base = txt(words[i], f.size, NSColor.white.withAlphaComponent(0.38), weight: .bold)
            place(base, spots[i].x, spots[i].y, in: g)
            let hi = txt(words[i], f.size, .white, weight: .bold)
            hi.l.shadowColor = accent.cgColor; hi.l.shadowOpacity = 0.9; hi.l.shadowRadius = f.size * 0.25; hi.l.shadowOffset = .zero
            place(hi, spots[i].x, spots[i].y, in: g); appear(hi.l, start(i))
            slide(hi.l, "position.y", from: -f.size * 0.12, at: start(i), dur: 0.3)
        }
        let pitch = u * 0.085
        func side(_ str: String, _ size: CGFloat, _ y: CGFloat, _ alpha: CGFloat, _ blur: Double) {
            guard !str.isEmpty else { return }
            let t = txt(str, fit(str, size, maxW: panelW * 0.84, weight: .semibold), NSColor.white.withAlphaComponent(alpha), weight: .semibold)
            if blur > 0, let b = CIFilter(name: "CIGaussianBlur") { b.setValue(blur, forKey: kCIInputRadiusKey); t.l.filters = [b] }
            place(t, area.width / 2, y, in: g)
            slide(t.l, "position.y", from: -pitch, at: 0, dur: 0.45)
        }
        let top = cy + f.block / 2
        let past = Array(history.suffix(2))
        for (k, line) in past.reversed().enumerated() { side(line, u * (0.06 - 0.01 * CGFloat(k)), top + pitch * CGFloat(k + 1), 0.4 - 0.15 * CGFloat(k), 1.5 + 1.5 * Double(k)) }
        side(next, u * 0.06, cy - f.block / 2 - pitch, 0.4, 1.5)
    }

    /// Swiss poster: the words stacked as huge left-aligned rows that slide in from alternating sides, outlined until sung.
    private func buildPoster(_ g: CALayer, _ next: String) {
        let rowsN = min(words.count, 4), per = Int(ceil(Double(words.count) / Double(rowsN)))
        let rows = stride(from: 0, to: words.count, by: per).map { Array($0..<min($0 + per, words.count)) }
        let x0 = area.width * 0.07, maxW = area.width * 0.86
        let base = u * (rows.count == 1 ? 0.45 : rows.count == 2 ? 0.3 : rows.count == 3 ? 0.23 : 0.19)
        var size = base
        for r in rows { size = min(size, fit(r.map { words[$0] }.joined(separator: " "), base, maxW: maxW)) }
        let top = (area.height + size * CGFloat(rows.count)) / 2
        let bar = CALayer()
        bar.backgroundColor = accent.cgColor
        bar.frame = CGRect(x: x0, y: area.height * 0.92, width: area.width * 0.16, height: u * 0.025)
        g.addSublayer(bar)
        for (r, row) in rows.enumerated() {
            let y = top - size * (CGFloat(r) + 0.5)
            var x = x0
            let rowStart = start(row[0])
            for i in row {
                let w = measure(words[i], size)
                let ol = txt(words[i], size, .clear, outline: ink.withAlphaComponent(0.8), outlineWidth: 2)
                place(ol, x + w / 2, y, in: g); appear(ol.l, rowStart)
                slide(ol.l, "position.x", from: (r % 2 == 0 ? -1 : 1) * area.width * 0.4, at: rowStart, dur: 0.35)
                let fill = txt(words[i], size, ink)
                place(fill, x + w / 2, y, in: g); appear(fill.l, start(i))
                if !done(i) {
                    let hot = txt(words[i], size, accent)
                    place(hot, x + w / 2, y, in: g); window(hot.l, start(i), end(i))
                }
                x += w + size * 0.22
            }
        }
        if !next.isEmpty {
            let small = fit(next.uppercased(), u * 0.035, maxW: area.width * 0.6, weight: .bold)
            let t = txt(next.uppercased(), small, ink.withAlphaComponent(0.5), weight: .bold)
            let under = top - size * (CGFloat(rows.count) + 0.08) - small  // below the last row, tails of its letters included
            place(t, x0 + t.w / 2, min(u * 0.22, under), in: g)
        }
    }

    /// Emphasize sung words while keeping the rest of the phrase readable over moving footage.
    private func buildVideoWords(_ g: CALayer, focus: Bool) {
        let face: NSFont.Weight = focus ? .semibold : .heavy
        let flow = flowFit(u * (focus ? 0.092 : 0.125), maxW: area.width * 0.74, maxH: u*0.38,
                           weight: face, lineK: 1.20, gapK: 0.18)
        let center = focus ? 0.39 : 0.54
        let points = flowSpots(flow, centerX: area.width/2, centerY: u*center)
        let pearl = accent.blended(withFraction: 0.50, of: .white) ?? .white
        let key = keyWord() ?? words.count/2
        for i in words.indices {
            let group = CALayer()
            group.position = points[i]
            group.shadowColor = NSColor.black.cgColor
            group.shadowOpacity = 0.92; group.shadowRadius = flow.size * 0.06
            group.shadowOffset = CGSize(width: 0, height: -1.5)
            g.addSublayer(group)
            let base = txt(words[i], flow.size, NSColor.white.withAlphaComponent(focus ? 0.46 : 0.55), weight: face)
            let bright = txt(words[i], flow.size, i == key ? pearl : .white, weight: face)
            for t in [base, bright] {
                t.l.mark = nil
                t.l.position = .zero
                group.addSublayer(t.l)
            }
            guard !done(i) else { continue }
            let at = start(i)
            if focus && !reduce && LyricStage.sweep {
                wipe(bright.l, at: at, dur: spoken(i, chars: words[i].count))
            } else { appear(bright.l, at) }
            guard !reduce else { continue }
            let duration = min(0.48, max(0.22, end(i)-at))
            let emphasis = CAKeyframeAnimation(keyPath: focus ? "position.y" : "transform.scale")
            if focus {
                emphasis.isAdditive = true
                emphasis.values = [0, flow.size * (calm ? 0.06 : 0.12), 0]
            } else {
                emphasis.values = [0.98, calm ? 1.07 : 1.13, 1]
            }
            emphasis.duration = duration; emphasis.beginTime = born + at
            emphasis.keyTimes = [0, 0.33, 1]; emphasis.calculationMode = .cubic
            group.add(emphasis, forKey: "sung")
            if focus {
                let dash = CALayer()
                dash.bounds = CGRect(x: 0, y: 0, width: bright.w*0.72, height: max(1.4, flow.size*0.032))
                dash.position = CGPoint(x: 0, y: -bright.h*0.52)
                dash.cornerRadius = dash.bounds.height/2; dash.backgroundColor = pearl.cgColor
                group.addSublayer(dash)
                window(dash, at, min(end(i), at+1.6))
            }
        }
    }

    // MARK: looks drawn with the video's own frames

    /// These show the video themselves, so the full picture behind them is hidden.
    private var ownsVideo: Bool { curLook == .videoLetters || curLook == .videoPanels }

    /// The one place that decides how much of the video backdrop shows. The card stays the same between video looks, so
    /// changing look only fades layers: nothing is torn down and nothing can flash.
    private func stageVideo() {
        guard let back = videoBack, let screen = video else { return }
        if mode == .takeover {
            let on = screen.picture && !ownsVideo
            if (back.opacity > 0) != on { reveal(back, on) }
        } else if let hold = videoHold, (hold.opacity > 0) == ownsVideo { reveal(hold, !ownsVideo) }
    }

    private func feedVideo() {
        guard let video else { return }
        if curLook.needsCopy { if video.onFrame == nil { video.onFrame = { [weak self] in self?.took($0) } } }
        else { video.onFrame = nil }
        stageVideo()
        if !warmed { warmed = true; Self.effectQueue.async { [effects] in effects.warmUp() } }
        if curLook != .videoFreeze { thaw() }
        if curLook != .videoBehind, let p = plate { plate = nil; fade(p, 0.2) }
        if curLook != .videoPanels, !strips.isEmpty {  // close up again while the full picture comes back behind
            for (i, s) in strips.enumerated() { move(s, to: stripHome(i), dur: 0.3); fade(s, 0.35) }
            strips = []
        }
    }

    private func dropVideoParts() {
        thaw(); strips = []; plate = nil; videoBack = nil; videoHold = nil
    }

    private func took(_ frame: VideoFrame) {
        func still(_ body: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit() }
        still { mirrors.allObjects.forEach { $0.contents = frame.contents } }
        guard !working else { return }
        if curLook == .videoBehind {
            working = true
            Self.effectQueue.async { [weak self] in
                let cut = self?.effects.cutout(frame)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.working = false
                    if let words = self.waiting { self.waiting = nil; self.reveal(words, true) }  // also when Vision failed: lyrics must show
                    guard self.curLook == .videoBehind, let cut, let back = self.videoBack else { return }
                    still {
                        if self.plate == nil {
                            let p = self.pictureLayer(back.bounds)
                            back.addSublayer(p); self.plate = p
                        }
                        self.plate?.contents = frame.contents
                        self.fronts.allObjects.forEach { $0.contents = cut }
                    }
                }
            }
        } else if curLook == .videoShot, CACurrentMediaTime() - lastColour > 0.25 {
            working = true; lastColour = CACurrentMediaTime()
            Self.effectQueue.async { [weak self] in
                let found = self?.effects.colour(frame)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.working = false
                    guard let found else { return }
                    self.shotColour = found
                    CATransaction.begin(); CATransaction.setDisableActions(false); CATransaction.setAnimationDuration(0.35)
                    self.fills.allObjects.forEach { $0.backgroundColor = found.cgColor }
                    CATransaction.commit()
                }
            }
        }
    }

    /// A layer that fills `rect` with a video frame, cropped rather than stretched.
    private func pictureLayer(_ rect: CGRect) -> CALayer {
        let l = CALayer()
        l.frame = rect; l.contentsGravity = .resizeAspectFill; l.masksToBounds = true
        return l
    }

    /// Scripts written without spaces are split into single characters, which must not be spaced like words.
    private var wordGap: CGFloat { words.filter { $0.count == 1 && $0.unicodeScalars.first!.value >= 0x2E80 }.count * 2 > words.count ? 0.03 : 0.22 }

    /// The word worth making huge: the longest one, or a short run of characters in scripts written without spaces.
    private func bigWord() -> (text: String, whole: Bool) {
        let k = keyWord() ?? words.indices.max { words[$0].count < words[$1].count } ?? 0
        if words[k].count == 1, let c = words[k].unicodeScalars.first, c.value >= 0x2E80 {
            return (words.prefix(4).joined(), words.count <= 4)
        }
        let bare = words[k].trimmingCharacters(in: .punctuationCharacters)
        return (bare.isEmpty ? words[k] : bare, words.count == 1)
    }

    /// The line's biggest word is a window onto the video, over the wallpaper; the whole line lights up small underneath.
    private func buildVideoLetters(_ g: CALayer) {
        let big = bigWord()
        let size = fit(big.text, u * 0.46, maxW: area.width * 0.88)
        let rim = accent.blended(withFraction: 0.6, of: .white) ?? .white
        let base = txt(big.text, size, rim, outline: rim, outlineWidth: -2.5)  // the rim, and the plain word until the first frame
        base.l.mark = nil
        base.l.shadowColor = NSColor.black.cgColor; base.l.shadowOpacity = 0.6; base.l.shadowRadius = size * 0.05; base.l.shadowOffset = .zero
        let group = CALayer()
        group.position = CGPoint(x: area.width / 2, y: u * 0.58)
        base.l.position = .zero
        group.addSublayer(base.l)
        let glyphs = txt(big.text, size, .white)
        glyphs.l.mark = nil
        let window = CALayer()  // clips the picture to the word's box, so the video fills the letters and not the spare room round them
        window.bounds = CGRect(origin: .zero, size: glyphs.l.bounds.size)
        window.position = .zero
        let picture = pictureLayer(CGRect(x: (window.bounds.width - glyphs.w) / 2, y: (window.bounds.height - glyphs.h) / 2, width: glyphs.w, height: glyphs.h))
        picture.contents = video?.picture == true ? video?.frame?.contents : nil
        window.addSublayer(picture)
        glyphs.l.frame = window.bounds
        window.mask = glyphs.l
        group.addSublayer(window)
        g.addSublayer(group)
        mirrors.add(picture)
        spring(group, "transform.scale", from: 0.86, to: 1, at: 0, damping: 15, stiffness: 180)
        guard !big.whole else { return }
        let f = flowFit(u * 0.068, maxW: area.width * 0.8, maxH: u * 0.2, weight: .bold, lineK: 1.15, gapK: wordGap)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: u * 0.58 - base.h * (big.text.contains { "gjpqyç,;".contains($0) } ? 0.54 : 0.44) - f.block / 2)
        for i in words.indices {
            let t = txt(words[i], f.size, .white, weight: .bold)
            t.l.mark = nil
            t.l.shadowColor = NSColor.black.cgColor; t.l.shadowOpacity = 0.9; t.l.shadowRadius = f.size * 0.1; t.l.shadowOffset = .zero
            place(t, spots[i].x, spots[i].y, in: g)
            light(t.l, start(i))
        }
    }

    /// Faint until `s`, then full.
    private func light(_ l: CALayer, _ s: Double) {
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0.42; a.toValue = 1; a.duration = 0.16
        a.beginTime = born + s; a.fillMode = .backwards
        l.add(a, forKey: "lit")
    }

    /// Huge words between the scene and the people in it.
    private func buildBehind(_ g: CALayer, in phrase: CALayer) {
        let f = flowFit(u * 0.30, maxW: area.width * 0.9, maxH: u * 0.66, lineK: 0.98, gapK: wordGap)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: u * 0.57)
        for i in words.indices {
            let t = txt(words[i], f.size, i == keyWord() ? lighter(accent) : .white)
            t.l.mark = nil
            t.l.shadowColor = NSColor.black.cgColor; t.l.shadowOpacity = 0.55; t.l.shadowRadius = f.size * 0.06; t.l.shadowOffset = .zero
            place(t, spots[i].x, spots[i].y, in: g)
            light(t.l, start(i))
            slide(t.l, "position.y", from: -f.size * 0.12, at: start(i), dur: 0.3)
        }
        guard video != nil else { return }
        let front = pictureLayer(CGRect(origin: .zero, size: area.size))
        phrase.addSublayer(front)
        fronts.add(front)
        guard plate == nil else { return }
        g.opacity = 0; waiting = g
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak g] in  // no frames (paused, or past the end): show them anyway
            if let g, let self, self.waiting === g { self.waiting = nil; self.reveal(g, true) }
        }
    }

    /// Words land hard, and the video stops dead and loses its colour on the one that matters (the whole of a shouted line).
    private func buildFreeze(_ g: CALayer) {
        let key = shout ? 0 : words.indices.max { words[$0].count < words[$1].count } ?? 0
        let f = flowFit(u * (shout ? 0.32 : 0.15), maxW: area.width * 0.84, maxH: u * (shout ? 0.6 : 0.42), lineK: 1.1, gapK: wordGap)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: u * 0.52)
        for i in words.indices {
            let hit = shout || (i == key && words[key].count > 1)
            let t = txt(words[i], f.size, hit ? lighter(accent) : .white)
            t.l.mark = nil
            t.l.shadowColor = NSColor.black.cgColor; t.l.shadowOpacity = 0.9; t.l.shadowRadius = f.size * 0.07; t.l.shadowOffset = .zero
            place(t, spots[i].x, spots[i].y, in: g)
            appear(t.l, start(i))
            if !done(i) { spring(t.l, "transform.scale", from: hit ? 1.9 : 1.15, to: 1, at: start(i), damping: 16, stiffness: 380) }
        }
        guard video != nil else { return }
        let from = born + d[key] - 0.05
        let until = from + (shout ? min(2.2, max(1.0, d[words.count] - d[0])) : min(0.65, max(0.35, end(key) - start(key))))
        freeze(from: from, until: until)
    }

    private func freeze(from: CFTimeInterval, until: CFTimeInterval) {
        let now = CACurrentMediaTime()
        freezes.forEach { $0.cancel() }; freezes = []
        guard until > now + 0.1 else { thaw(); return }
        if !(quiet && frozen != nil) {  // a clock correction in the middle of a freeze keeps it
            thaw()
            let stop = DispatchWorkItem { [weak self] in self?.stopFrame() }
            freezes.append(stop)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, from - now), execute: stop)
        }
        let go = DispatchWorkItem { [weak self] in self?.thaw() }
        freezes.append(go)
        DispatchQueue.main.asyncAfter(deadline: .now() + (until - now), execute: go)
    }

    private func stopFrame() {
        guard curLook == .videoFreeze, let hold = videoHold, let back = videoBack, let video, video.picture, let frame = video.frame else { return }
        let still = pictureLayer(hold.frame)
        still.contents = frame.contents
        CATransaction.begin(); CATransaction.setDisableActions(true)
        back.insertSublayer(still, above: hold)
        CATransaction.commit()
        frozen = still
        Self.effectQueue.async { [weak self] in
            guard let grey = self?.effects.grey(frame) else { return }
            DispatchQueue.main.async {
                guard let self, self.frozen === still else { return }
                let drained = self.pictureLayer(still.bounds)
                drained.contents = grey
                let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.14
                drained.add(a, forKey: "drain")
                still.addSublayer(drained)
                guard self.lively else { return }
                let push = CABasicAnimation(keyPath: "transform.scale"); push.fromValue = 1; push.toValue = 1.05; push.duration = 0.5
                push.timingFunction = CAMediaTimingFunction(name: .easeOut); push.fillMode = .forwards; push.isRemovedOnCompletion = false
                still.add(push, forKey: "push")
            }
        }
    }

    private func thaw() {
        freezes.forEach { $0.cancel() }; freezes = []
        if let f = frozen { frozen = nil; fade(f, 0.14) }
    }

    private func stripHome(_ i: Int) -> CGPoint { CGPoint(x: area.width * (CGFloat(i) + 0.5) / 3, y: area.height / 2) }

    private func move(_ l: CALayer, to p: CGPoint, dur: Double, through: CGPoint? = nil) {
        let now = l.presentation()?.position ?? l.position
        CATransaction.begin(); CATransaction.setDisableActions(true); l.position = p; CATransaction.commit()
        guard !reduce else { return }
        let a = CAKeyframeAnimation(keyPath: "position")
        a.values = ([now] + (through.map { [$0] } ?? []) + [p]).map { NSValue(point: $0) }
        a.keyTimes = through == nil ? [0, 1] : [0, 0.3, 1]
        a.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 0.2, 0.75, 0.2, 1), count: a.values!.count - 1)
        a.duration = dur
        l.add(a, forKey: "move")
    }

    /// The picture is three upright strips. On each new line they close into one picture and slide apart a different way.
    private func splitPanels() {
        guard let clip, let back = videoBack, let video else { return }
        if strips.isEmpty {
            for i in 0..<3 {
                let strip = CALayer()
                strip.bounds = CGRect(x: 0, y: 0, width: ceil(area.width / 3) + 1, height: area.height)  // a hair wide: no seam when closed
                strip.position = stripHome(i)
                strip.masksToBounds = true
                let picture = pictureLayer(CGRect(x: -area.width * CGFloat(i) / 3, y: 0, width: area.width, height: area.height))
                picture.contents = video.picture ? video.frame?.contents : nil
                strip.addSublayer(picture)
                mirrors.add(picture)
                clip.insertSublayer(strip, above: strips.last ?? back)
                strips.append(strip)
            }
        }
        guard !quiet else { return }
        let ways: [[CGFloat]] = [[1, -1, 1], [-1, 0.2, 1], [-1, 1, -1], [1, 0.2, -1]]
        let lift = area.height * (lively ? 0.06 : 0.035), gap = area.width * 0.014
        for (i, s) in strips.enumerated() {
            let home = stripHome(i)
            move(s, to: CGPoint(x: home.x + CGFloat(i - 1) * gap, y: home.y + ways[phraseIndex][i] * lift), dur: lively ? 0.55 : 0.8, through: home)
        }
    }

    /// Sung words take the colour of the shot on screen, and change with it.
    private func buildShot(_ g: CALayer) {
        let f = flowFit(u * 0.13, maxW: area.width * 0.78, maxH: u * 0.42, lineK: 1.15, gapK: wordGap)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: u * 0.46)
        for i in words.indices {
            let base = txt(words[i], f.size, NSColor.white.withAlphaComponent(0.5))
            base.l.mark = nil
            base.l.shadowColor = NSColor.black.cgColor; base.l.shadowOpacity = 1; base.l.shadowRadius = f.size * 0.08; base.l.shadowOffset = .zero
            place(base, spots[i].x, spots[i].y, in: g)
            let glyphs = txt(words[i], f.size, .white)
            glyphs.l.mark = nil
            let fill = CALayer()
            fill.frame = base.l.frame
            fill.backgroundColor = (shotColour ?? lighter(accent)).cgColor
            glyphs.l.frame = fill.bounds
            fill.mask = glyphs.l
            g.addSublayer(fill)
            fills.add(fill)
            appear(fill, start(i))
        }
    }

    /// A movie subtitle: serif words fade in one by one in the lower third while the frame pushes in slowly, with a light leak.
    private func buildFilm(_ g: CALayer) {
        let f = flowFit(u * 0.085, maxW: area.width * 0.78, maxH: u * 0.3, weight: .regular, lineK: 1.2, serif: true)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: u * 0.34)
        for i in words.indices {
            let t = txt(words[i], f.size, tone(srgbRed: 1, green: 0.96, blue: 0.88, alpha: 1), weight: .regular, serif: true)
            t.l.mark = nil
            t.l.shadowOpacity = 0.85; t.l.shadowRadius = f.size*0.08; t.l.shadowOffset = CGSize(width: 0, height: -2)
            place(t, spots[i].x, spots[i].y, in: g)
            if done(i) { continue }
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = min(0.30, max(0.09, end(i)-start(i))); a.beginTime = born + start(i); a.fillMode = .backwards
            t.l.add(a, forKey: "fade")
        }
        guard lively, playerFrame == nil else { return }
        let total = max(d[words.count], 1) + 2
        let push = CABasicAnimation(keyPath: "transform.scale")
        push.fromValue = 1.0; push.toValue = 1.05; push.duration = total; push.beginTime = born; push.fillMode = .backwards
        g.transform = CATransform3DMakeScale(1.05, 1.05, 1)
        g.add(push, forKey: "push")
        if !quiet {
            let leak = CAGradientLayer()
            leak.type = .radial; leak.startPoint = CGPoint(x: 0.5, y: 0.5); leak.endPoint = CGPoint(x: 1, y: 1)
            leak.colors = [tone(srgbRed: 1, green: 0.55, blue: 0.2, alpha: 0.55).cgColor, NSColor.clear.cgColor]
            leak.bounds = CGRect(x: 0, y: 0, width: u, height: u)
            leak.position = CGPoint(x: Bool.random() ? 0 : area.width, y: u * CGFloat.random(in: 0.4...1.0))
            leak.opacity = 0
            let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [0.0, 0.7, 0.0]; o.duration = 1.6; o.beginTime = born
            leak.add(o, forKey: "leak")
            g.insertSublayer(leak, at: 0)
        }
    }

    /// The words sit on a ring that turns so the sung word comes round to the top, where it is shown big in the middle.
    private func buildOrbit(_ g: CALayer) {
        let n = words.count
        let cx = area.width / 2, cy = u * 0.5, r = min(u * 0.34, area.width*0.36)
        let ringPath = CAShapeLayer()
        ringPath.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        ringPath.fillColor = nil; ringPath.strokeColor = ink.withAlphaComponent(0.15).cgColor; ringPath.lineWidth = u * 0.004
        ringPath.position = CGPoint(x: cx, y: cy)
        g.addSublayer(ringPath)
        let ring = CALayer()
        ring.position = CGPoint(x: cx, y: cy)
        g.addSublayer(ring)
        let total = max(d[n], 0.5)
        var m = 0.0
        var times = (0..<n).map { i -> NSNumber in m = min(max(m, i == 0 ? 0 : start(i) / total), 1); return NSNumber(value: m) }
        var angles = (0..<n).map { -2 * Double.pi * Double($0) / Double(n) }
        // Hold the final orientation while the last note rings out.
        times.append(1)
        angles.append(angles[n-1])
        let baseSize = u * (n <= 6 ? 0.07 : n <= 10 ? 0.055 : 0.04)
        for i in words.indices {
            let ang = Double.pi / 2 + 2 * Double.pi * Double(i) / Double(n)
            let pos = CGPoint(x: r * CGFloat(cos(ang)), y: r * CGFloat(sin(ang)))
            let wsize = fit(words[i], baseSize, maxW: min(area.width*0.26, r*5/CGFloat(n)), weight: .bold)
            let dim = txt(words[i], wsize, ink.withAlphaComponent(0.35), weight: .bold)
            dim.l.position = pos; ring.addSublayer(dim.l)
            let lit = txt(words[i], wsize, ink, weight: .bold)
            lit.l.position = pos; ring.addSublayer(lit.l); appear(lit.l, start(i))
            if lively && n > 1 {  // keep every word upright while the ring turns
                for l in [dim.l, lit.l] {
                    let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                    a.values = angles.map { -$0 }; a.keyTimes = times; a.calculationMode = .linear
                    a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: n)
                    a.duration = total; a.beginTime = born; a.fillMode = .backwards
                    l.transform = CATransform3DMakeRotation(-CGFloat(angles[n-1]), 0, 0, 1)
                    l.add(a, forKey: "upright")
                }
            }
            if !done(i) {
                let big = txt(words[i], fit(words[i], u * 0.2, maxW: r * 1.5), ink)
                place(big, cx, cy, in: g); window(big.l, start(i), end(i))
                spring(big.l, "transform.scale", from: 0.7, to: 1, at: start(i), damping: 12, stiffness: 260)
            }
        }
        if lively && n > 1 {
            let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            a.values = angles; a.keyTimes = times; a.calculationMode = .linear
            a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: n)
            a.duration = total; a.beginTime = born; a.fillMode = .backwards
            ring.add(a, forKey: "turn")
            ring.transform = CATransform3DMakeRotation(CGFloat(angles[n - 1]), 0, 0, 1)
        }
    }

    /// Chunky colourful stickers with a white outline, tilted, that pop onto the page as they are sung.
    private func buildSticker(_ g: CALayer) {
        let cols = palette + popBase
        let f = flowFit(u * 0.17, maxW: area.width * 0.8, maxH: u * 0.78, weight: .black, lineK: 1.4, gapK: 0.4)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: area.height / 2)
        for i in words.indices {
            let col = lighter(cols[i % cols.count])
            let t = txt(words[i], f.size, col, weight: .black, outline: .white, outlineWidth: -7)
            t.l.shadowColor = NSColor.black.cgColor; t.l.shadowOpacity = 0.3; t.l.shadowRadius = f.size * 0.08; t.l.shadowOffset = CGSize(width: 0, height: -f.size * 0.05)
            place(t, spots[i].x, spots[i].y + CGFloat.random(in: -0.05...0.05) * f.size, in: g)
            let tilt = CGFloat.random(in: -0.13...0.13)
            t.l.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
            appear(t.l, start(i))
            spring(t.l, "transform.scale", from: 0.2, to: 1, at: start(i), damping: 8, stiffness: 300)
        }
    }

    /// Reveals a layer left to right over `dur` seconds from `at`, like ink flowing or fog clearing.
    private func wipe(_ l: CALayer, at s: Double, dur: Double) {
        let mask = CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        mask.anchorPoint = CGPoint(x: 0, y: 0.5)
        mask.bounds = l.bounds
        mask.position = CGPoint(x: 0, y: l.bounds.midY)
        l.mask = mask
        let a = CABasicAnimation(keyPath: "transform.scale.x")
        a.fromValue = 0; a.toValue = 1; a.duration = max(0.15, dur); a.beginTime = born + s; a.fillMode = .backwards
        mask.add(a, forKey: "wipe")
    }

    private func panel(_ rect: CGRect, _ color: NSColor, radius: CGFloat, in parent: CALayer) -> CALayer {
        let l = CALayer()
        l.frame = rect; l.backgroundColor = color.cgColor; l.cornerRadius = radius
        parent.addSublayer(l)
        return l
    }

    /// A polaroid dropped on the screen: the album colours as the photo, the line written on the white strip below.
    private func buildPolaroid(_ g: CALayer, strip: Bool = false) {
        let cw = min(u * (strip ? 1.14 : 0.70), area.width * 0.7), m = cw * 0.05, photoH = strip ? cw * 0.30 : cw * 0.75
        let f = flowFit(cw * 0.12, maxW: cw - 2 * m, maxH: cw * 0.34, weight: .bold, lineK: 1.15)
        let capH = max(cw * (strip ? 0.18 : 0.3), f.block + m * 1.4), ch = m + photoH + capH
        let card = CALayer()
        card.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
        card.position = CGPoint(x: area.width / 2, y: area.height / 2)
        card.backgroundColor = NSColor(white: 0.96, alpha: 1).cgColor; card.cornerRadius = cw * 0.015
        card.shadowColor = NSColor.black.cgColor; card.shadowOpacity = 0.5; card.shadowRadius = u * 0.03; card.shadowOffset = CGSize(width: 0, height: -u * 0.015)
        card.setAffineTransform(CGAffineTransform(rotationAngle: reduce ? 0 : [0.042, -0.048, 0.027, -0.035][phraseIndex]))
        g.addSublayer(card)
        let illustrations: [Look] = [.nocturne, .tide, .metro, .sakura]
        if strip {
            let side = (cw - 2.6*m)/3
            for i in 0..<3 {
                let photo = cover == nil ? albumArt(illustrations[(i+phraseIndex)%illustrations.count], size: CGSize(width: side, height: photoH)) : CALayer()
                photo.frame = CGRect(x: m + CGFloat(i)*(side+m*0.3), y: ch-m-photoH, width: side, height: photoH)
                if let cover {
                    photo.contents = cover; photo.contentsGravity = .resizeAspectFill
                    if i != 1 { photo.contentsRect = CGRect(x: i == 0 ? 0 : 0.45, y: i == 0 ? 0.1 : 0.38, width: 0.55, height: 0.55) }
                }
                photo.masksToBounds = true; card.addSublayer(photo)
                if !quiet && !reduce { appear(photo, Double(i)*0.11) }
            }
        } else {
            let rect = CGRect(x: m, y: ch - m - photoH, width: cw - 2 * m, height: photoH)
            let photo = cover == nil ? albumArt(illustrations[phraseIndex], size: rect.size) : CALayer()
            photo.frame = rect
            if let cover { photo.contents = cover; photo.contentsGravity = .resizeAspectFill }
            photo.masksToBounds = true
            card.addSublayer(photo)
        }
        let tape = panel(CGRect(x: cw * 0.36, y: ch - m * 0.55, width: cw * 0.28, height: m * 1.1), NSColor(white: 1, alpha: 0.55), radius: 1, in: card)
        tape.transform = CATransform3DMakeRotation(0.05, 0, 0, 1)
        let ink = NSColor(white: 0.13, alpha: 1)
        let spots = flowSpots(f, centerX: cw / 2, centerY: capH / 2 + (m * 0.2))
        for i in words.indices {
            let t = txt(words[i], f.size, ink, weight: .bold)
            place(t, spots[i].x, spots[i].y, in: card)
            appear(t.l, start(i))
        }
        if !quiet { slide(card, "position.y", from: u * 0.09, at: 0, dur: 0.44) }
    }

    /// A green motorway sign: white border, white capitals, lit up as each word is sung.
    private func buildRoadSign(_ g: CALayer) {
        let maxW = min(area.width * 0.86, u * 1.6)
        let f = flowFit(u * 0.16, maxW: maxW * 0.86, maxH: u * 0.5, weight: .bold, lineK: 1.12)
        let w = (f.rowW.max() ?? 0) + f.size * 1.4, h = f.block + f.size * 1.2
        let cx = area.width / 2, cy = area.height / 2
        let sign = panel(CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h), tone(srgbRed: 0.0, green: 0.36, blue: 0.24, alpha: 1), radius: f.size * 0.3, in: g)
        sign.name = "ornament"; sign.borderColor = NSColor.white.cgColor; sign.borderWidth = f.size * 0.07
        sign.shadowColor = NSColor.black.cgColor; sign.shadowOpacity = 0.5; sign.shadowRadius = u * 0.03; sign.shadowOffset = CGSize(width: 0, height: -u * 0.015)
        let spots = flowSpots(f, centerX: cx, centerY: cy)
        for i in words.indices {
            let t = txt(words[i], f.size, .white, weight: .bold)
            place(t, spots[i].x, spots[i].y, in: g)
            appear(t.l, start(i))
        }
        slide(sign, "position.x", from: -u * 0.3, at: 0, dur: 0.25)
    }

    /// A till receipt in a monospace face: the line prints onto the paper word by word.
    private func buildReceipt(_ g: CALayer) {
        let size = u * 0.05, lh = size * 1.55
        let cw = ("M" as NSString).size(withAttributes: [.font: font(size, .medium, false, true)]).width
        let cols = max(10, Int(min(area.width * 0.8, u * 0.9) / cw))
        var rows: [[(i: Int, col: Int)]] = [[]]
        var col = 0
        for i in words.indices {
            let len = words[i].count
            if col > 0 && col + 1 + len > cols { rows.append([]); col = 0 }
            if col > 0 { col += 1 }
            rows[rows.count - 1].append((i, col)); col += len
        }
        let pw = CGFloat(cols) * cw + size * 2.4, ph = CGFloat(rows.count + 5) * lh + size
        let cx = area.width / 2, top = area.height / 2 + ph / 2
        let paper = panel(CGRect(x: cx - pw / 2, y: top - ph, width: pw, height: ph), tone(srgbRed: 0.97, green: 0.96, blue: 0.92, alpha: 1), radius: 2, in: g)
        paper.name = "ornament"; paper.shadowColor = NSColor.black.cgColor; paper.shadowOpacity = 0.45; paper.shadowRadius = u * 0.025; paper.shadowOffset = CGSize(width: 0, height: -u * 0.012)
        let ink = NSColor(white: 0.14, alpha: 1)
        let x0 = cx - CGFloat(cols) * cw / 2
        func line(_ s: String, _ r: Int, _ a: CGFloat = 1) {
            let t = txt(s, size, ink.withAlphaComponent(a), weight: .medium, mono: true)
            place(t, cx, top - lh * (CGFloat(r) + 1.3), in: g)
        }
        let dashes = String(repeating: "-", count: cols)
        line(dashes, 0, 0.5); line("DRIFTLIGHT  NOW PLAYING", 1, 0.8); line(dashes, 2, 0.5)
        for (r, row) in rows.enumerated() {
            for (i, c0) in row {
                let t = txt(words[i], size, ink, weight: .medium, mono: true)
                place(t, x0 + (CGFloat(c0) + CGFloat(words[i].count) / 2) * cw, top - lh * (CGFloat(r) + 4.3), in: g)
                appear(t.l, start(i))
            }
        }
        line(dashes, rows.count + 3, 0.5)
        slide(paper, "position.y", from: u * 0.25, at: 0, dur: 0.3)
    }

    /// Theatre lights: a dark board ringed by warm bulbs that chase round it, the words glowing inside.
    private func buildBulbs(_ g: CALayer) {
        let f = flowFit(u * 0.2, maxW: min(area.width * 0.78, u * 1.5), maxH: u * 0.5, weight: .black, lineK: 1.1)
        let w = (f.rowW.max() ?? 0) + f.size * 1.4, h = f.block + f.size * 1.1
        let cx = area.width / 2, cy = area.height / 2
        let board = panel(CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h), tone(srgbRed: 0.08, green: 0.05, blue: 0.06, alpha: 0.92), radius: f.size * 0.25, in: g)
        board.name = "ornament"
        let warm = tone(srgbRed: 1.0, green: 0.82, blue: 0.45, alpha: 1)
        let step = u * 0.075, r = u * 0.013
        var pts: [CGPoint] = []
        let nx = max(3, Int(w / step)), ny = max(2, Int(h / step))
        for k in 0..<nx { pts.append(CGPoint(x: board.frame.minX + w * CGFloat(k) / CGFloat(nx), y: board.frame.maxY)) }
        for k in 0..<ny { pts.append(CGPoint(x: board.frame.maxX, y: board.frame.maxY - h * CGFloat(k) / CGFloat(ny))) }
        for k in 0..<nx { pts.append(CGPoint(x: board.frame.maxX - w * CGFloat(k) / CGFloat(nx), y: board.frame.minY)) }
        for k in 0..<ny { pts.append(CGPoint(x: board.frame.minX, y: board.frame.minY + h * CGFloat(k) / CGFloat(ny))) }
        for (k, p) in pts.enumerated() {
            let b = CALayer()
            b.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2); b.position = p; b.cornerRadius = r
            b.backgroundColor = warm.cgColor
            b.shadowColor = warm.cgColor; b.shadowOpacity = 0.9; b.shadowRadius = r * 1.6; b.shadowOffset = .zero
            b.shadowPath = CGPath(ellipseIn: b.bounds, transform: nil)  // a known shape keeps 80 glowing bulbs cheap to draw
            g.addSublayer(b)
            if !reduce {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = 1; a.toValue = 0.3; a.duration = 0.45; a.autoreverses = true; a.repeatCount = .infinity
                a.timeOffset = Double(k) * 0.06
                b.add(a, forKey: "chase")
            }
        }
        let spots = flowSpots(f, centerX: cx, centerY: cy)
        for i in words.indices {
            let t = txt(words[i], f.size, tone(srgbRed: 1, green: 0.95, blue: 0.82, alpha: 1), weight: .black)
            t.l.shadowColor = warm.cgColor; t.l.shadowOpacity = 0.7; t.l.shadowRadius = f.size * 0.12; t.l.shadowOffset = .zero
            place(t, spots[i].x, spots[i].y, in: g)
            appear(t.l, start(i))
        }
        spring(board, "transform.scale", from: 0.9, to: 1, at: 0)
    }

    private func rotatedBar(_ w: CGFloat, _ h: CGFloat, _ color: NSColor, angle: CGFloat, at c: CGPoint, in parent: CALayer) -> CALayer {
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: w, height: h); l.position = c; l.backgroundColor = color.cgColor
        l.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        parent.addSublayer(l)
        return l
    }

    private func spikes(_ r0: CGFloat, _ r1: CGFloat, count: Int) -> CGPath {
        let p = CGMutablePath()
        for k in 0..<(count * 2) {
            let a = CGFloat(k) / CGFloat(count * 2) * 2 * .pi, r = k % 2 == 0 ? r1 * CGFloat.random(in: 0.7...1.0) : r0
            let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    /// Persona 5 style: slanted red, black and white bars slam in behind the line, and each word is a skewed cut-out
    /// panel in capitals that stamps down as it is sung.
    private func buildPersona(_ g: CALayer) {
        let red = tone(srgbRed: 0.92, green: 0.06, blue: 0.13, alpha: 1)
        let cx = area.width / 2, cy = area.height / 2
        let f = flowFit(u * 0.17, maxW: area.width * 0.8, maxH: u * 0.6, weight: .black, lineK: 1.5, gapK: 0.5)
        let angle = CGFloat.random(in: 0.06...0.16) * (Bool.random() ? 1 : -1)
        let band = (f.block + f.size * 1.6) * (mode == .wallpaper ? 0.68 : 1), long = hypot(area.width, area.height) * 1.2
        let black = rotatedBar(long, band * 1.5, NSColor(white: 0.04, alpha: 0.94), angle: angle, at: CGPoint(x: cx, y: cy), in: g)
        let white = rotatedBar(long, band * 0.12, .white, angle: angle, at: CGPoint(x: cx, y: cy + band * 0.95), in: g)
        let redBar = rotatedBar(long, band * 0.95, red, angle: angle + 0.035, at: CGPoint(x: cx, y: cy), in: g)
        for (k, l) in [black, white, redBar].enumerated() { slide(l, "position.x", from: (k % 2 == 0 ? -1 : 1) * area.width * 0.6, at: 0, dur: 0.2 + 0.04 * Double(k)) }
        let burst = CAShapeLayer()
        burst.path = spikes(u * 0.12, u * 0.42, count: 14); burst.position = CGPoint(x: cx + CGFloat.random(in: -0.25...0.25) * area.width, y: cy)
        burst.fillColor = NSColor.white.withAlphaComponent(0.9).cgColor
        g.addSublayer(burst)
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.9; fade.toValue = 0; fade.duration = 0.4; fade.isRemovedOnCompletion = false; fade.fillMode = .forwards
        burst.add(fade, forKey: "fade")
        let spots = flowSpots(f, centerX: cx, centerY: cy)
        let fills: [(NSColor, NSColor)] = [(.white, NSColor(white: 0.05, alpha: 1)), (NSColor(white: 0.05, alpha: 1), .white), (.white, red)]
        for i in words.indices {
            let (bg, fg) = fills[i % fills.count]
            let t = txt(words[i].uppercased(), f.size, fg, weight: .black)
            let box = CALayer()
            let pad = f.size * 0.28
            box.bounds = CGRect(x: 0, y: 0, width: t.w + pad * 2, height: t.h * 0.95)
            box.position = CGPoint(x: spots[i].x, y: spots[i].y + CGFloat.random(in: -0.12...0.12) * f.size)
            box.backgroundColor = bg.cgColor
            var tr = CATransform3DMakeRotation(CGFloat.random(in: -0.1...0.1), 0, 0, 1)
            tr.m21 = -0.22  // the italic lean of the panels
            box.transform = tr
            t.l.position = CGPoint(x: box.bounds.midX, y: box.bounds.midY)
            box.addSublayer(t.l)
            g.addSublayer(box)
            appear(box, start(i))
            spring(box, "transform.scale", from: 1.7, to: 1, at: start(i), damping: 11, stiffness: 420)
        }
    }

    /// A phantom thieves' calling card: a cream card with a red star, the line cut out of other print and pasted on.
    private func buildCallingCard(_ g: CALayer) {
        let red = tone(srgbRed: 0.85, green: 0.07, blue: 0.14, alpha: 1)
        let cw = min(area.width * 0.78, u * 1.5)
        let f = flowFit(cw * 0.1, maxW: cw * 0.84, maxH: u * 0.5, weight: .black, lineK: 1.5, gapK: 0.35)
        let ch = f.block + cw * 0.3
        let card = CALayer()
        card.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
        card.position = CGPoint(x: area.width / 2, y: area.height / 2)
        card.backgroundColor = tone(srgbRed: 0.96, green: 0.93, blue: 0.85, alpha: 1).cgColor
        card.name = "ornament"; card.borderColor = red.cgColor; card.borderWidth = cw * 0.012
        card.shadowColor = NSColor.black.cgColor; card.shadowOpacity = 0.5; card.shadowRadius = u * 0.03; card.shadowOffset = CGSize(width: 0, height: -u * 0.015)
        card.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat.random(in: -0.06...0.06)))
        g.addSublayer(card)
        let star = CAShapeLayer()
        let sp = CGMutablePath(), sr = cw * 0.06
        for k in 0..<10 {
            let a = .pi / 2 + CGFloat(k) / 10 * 2 * .pi, r = k % 2 == 0 ? sr : sr * 0.42
            let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
            if k == 0 { sp.move(to: pt) } else { sp.addLine(to: pt) }
        }
        sp.closeSubpath()
        star.path = sp; star.fillColor = red.cgColor; star.position = CGPoint(x: cw * 0.09, y: ch - cw * 0.09)
        card.addSublayer(star)
        let spots = flowSpots(f, centerX: cw / 2, centerY: (ch - cw * 0.06) / 2)
        let faces: [(NSFont.Weight, Bool)] = [(.black, false), (.regular, true), (.heavy, false), (.bold, true)]
        let bgs: [NSColor] = [.white, NSColor(white: 0.08, alpha: 1), tone(srgbRed: 0.98, green: 0.87, blue: 0.55, alpha: 1), red]
        for i in words.indices {
            let (wt, serif) = faces[i % faces.count], bg = bgs[(i * 3 + 1) % bgs.count]
            let fg: NSColor = (bg == bgs[1] || bg == red) ? .white : NSColor(white: 0.08, alpha: 1)
            let t = txt(words[i], f.size * (serif ? 0.95 : 1), fg, weight: wt, serif: serif)
            let box = CALayer()
            box.bounds = CGRect(x: 0, y: 0, width: t.w + f.size * 0.3, height: t.h * 0.92)
            box.position = CGPoint(x: spots[i].x, y: spots[i].y + CGFloat.random(in: -0.08...0.08) * f.size)
            box.backgroundColor = bg.cgColor
            box.transform = CATransform3DMakeRotation(CGFloat.random(in: -0.07...0.07), 0, 0, 1)
            t.l.position = CGPoint(x: box.bounds.midX, y: box.bounds.midY)
            box.addSublayer(t.l)
            card.addSublayer(box)
            appear(box, start(i))
            spring(box, "transform.scale", from: 1.25, to: 1, at: start(i), damping: 11, stiffness: 360)
        }
        slide(card, "position.y", from: u * 0.3, at: 0, dur: 0.28)
    }

    /// Measure both readings before placing anything. Keep them inside the lyric's
    /// coordinate system so a cut, tilt, beat or exit carries the entire phrase.
    private func readings(_ roman: String, _ trans: String) -> CALayer? {
        guard !roman.isEmpty || !trans.isEmpty else { return nil }
        let group = CALayer()
        group.name = "readings"
        let width = area.width * 0.78
        let unit = min(u, area.width * 0.8)
        let tint = accent.blended(withFraction: 0.64, of: .white) ?? .white
        var rows: [LyricText] = []
        var measured: CGFloat = 0
        var height: CGFloat = 0
        for (value, primary) in [(roman, true), (trans, false)] where !value.isEmpty {
            var size = unit * (primary ? 0.031 : 0.028)
            let color = primary ? tint : NSColor.white.withAlphaComponent(0.88)
            while true {
                let face = font(size, primary ? .semibold : .medium, curLook == .film, curLook == .terminal || curLook == .code)
                let text = NSAttributedString(string: value, attributes: [.font: face, .foregroundColor: color, .kern: size * 0.018])
                let h = ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 2
                if h > unit * 0.13 && size > 11 { size *= 0.9; continue }
                let rowWidth = min(width, ceil(text.size().width) + 4)
                measured = max(measured, rowWidth)
                if !rows.isEmpty { height += unit * 0.006 }
                height += h
                let row = LyricText(text, box: CGRect(x: (width-rowWidth)/2, y: -height, width: rowWidth, height: h), align: .center, scale: scale)
                row.shadowColor = NSColor.black.cgColor
                row.shadowOffset = CGSize(width: 0, height: -1)
                row.shadowOpacity = 0.92
                row.shadowRadius = size * 0.14
                rows.append(row)
                break
            }
        }
        group.bounds = CGRect(x: (width-measured)/2, y: -height, width: measured, height: height)
        for (i, row) in rows.enumerated() {
            group.addSublayer(row)
            if quiet { continue }
            let delay = 0.045 * Double(i + 1)
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0; a.toValue = 1; a.duration = 0.26 / rate
            a.beginTime = born + delay; a.fillMode = .backwards
            row.add(a, forKey: "reading")
            slide(row, "position.y", from: -unit * 0.018, at: delay, dur: 0.42)
        }
        return group
    }

    private func compose(_ notes: CALayer?, in g: CALayer, clip: CALayer) {
        var text = CGRect.null
        func collect(_ layer: CALayer) {
            if layer.name == "bleed" { return }  // runs off the screen on purpose
            if layer.name == "ornament" {
                text = text.union(layer.convert(layer.bounds, to: g))
            } else if let t = layer as? LyricText {
                let r = t.convert(t.bounds.insetBy(dx: t.room, dy: t.room), to: g)
                if r.width.isFinite && r.height.isFinite { text = text.union(r) }
            } else {
                if layer.name == "pixelWord" { text = text.union(layer.convert(layer.bounds, to: g)) }
                layer.sublayers?.forEach(collect)
            }
        }
        if lively && (curLook == .marquee || curLook == .karaoke) {
            g.masksToBounds = mode == .card  // elsewhere the next screen shows what runs off
            text = CGRect(x: g.bounds.midX - area.width * 0.3, y: u * 0.2, width: area.width * 0.6, height: u * 0.48)  // the strip runs off both edges
        } else { collect(g) }
        if curLook == .polaroid || curLook == .contact, let card = g.sublayers?.first { text = text.union(card.frame) }
        if curLook == .orbit {
            let radius = min(u * 0.34, area.width*0.36) + u*0.05
            text = text.union(CGRect(x: g.bounds.midX-radius, y: g.bounds.midY-radius, width: 2*radius, height: 2*radius))
        }
        if text.isNull { text = g.bounds }
        var safe = clip.bounds.insetBy(dx: area.width * 0.035, dy: u * 0.065)
        safe.origin.x += insets.left; safe.origin.y += insets.bottom + hudPad.bottom
        safe.size.width -= insets.left + insets.right; safe.size.height -= insets.top + insets.bottom + hudPad.top + hudPad.bottom
        if curLook.stacks { safe = safe.insetBy(dx: safe.width * 0.20, dy: safe.height * 0.04) }
        // Scale only the artwork and original lettering. The supporting type stays
        // at reading size even when the look uses oversized or rotated lettering.
        if let playerFrame {
            if mode == .takeover { safe.origin.y = insets.bottom + u*0.012 }
            safe.size.height = max(1, playerFrame.minY - safe.minY - u*0.017)
        } else if curLook.usesVideo && mode != .wallpaper {
            let inset = max(0, u*0.115-safe.minY)
            safe.origin.y += inset; safe.size.height -= inset
        }
        let gap = min(safe.height * 0.09, u * (playerFrame == nil ? 0.018 : 0.009))
        let notesScale = notes.map { min(1, safe.width / $0.bounds.width, safe.height * 0.48 / $0.bounds.height) } ?? 1
        let reserved = notes.map { $0.bounds.height * notesScale + gap } ?? 0
        let frame = g.convert(text, to: clip)
        let factor = min(1, safe.width / max(1, frame.width), (safe.height-reserved) / max(1, frame.height))
        g.transform = CATransform3DScale(g.transform, factor, factor, 1)
        if let push = g.animation(forKey: "push")?.copy() as? CABasicAnimation {
            push.fromValue = factor
            push.toValue = factor * (curLook == .film ? 1.05 : 1.12)
            g.add(push, forKey: "push")
        }
        let r = g.convert(text, to: clip)
        let centered = curLook.stacks || playerFrame != nil
        let x = centered ? safe.midX : min(max(frame.midX, safe.minX + r.width/2), safe.maxX - r.width/2)
        let y = centered ? safe.midY + reserved/2 : min(max(frame.midY, safe.minY + reserved + r.height/2), safe.maxY - r.height/2)
        g.position.x += x - r.midX
        g.position.y += y - r.midY
        if let notes {
            notes.transform = CATransform3DMakeScale(notesScale, notesScale, 1)
            let half = notes.frame.width/2
            notes.position = CGPoint(x: min(max(x, safe.minX+half), safe.maxX-half),
                                     y: curLook == .videoBehind && video != nil ? safe.minY + notes.frame.height/2  // off the singer's face
                                        : y - r.height/2 - gap - notes.frame.height/2)
            clip.addSublayer(notes)
        }
    }

    /// The words sit on a ribbon along a gentle wave whose height follows the music (see `audio`).
    private func buildRibbon(_ g: CALayer) {
        let n = words.count
        var size = u * 0.11
        var total: CGFloat = 0
        for _ in 0..<6 {
            total = words.reduce(0) { $0 + measure($1, size) } + size * 0.3 * CGFloat(max(n - 1, 0))
            if total <= area.width * 0.86 { break }
            size *= 0.85
        }
        let line = CAShapeLayer()
        line.frame = CGRect(origin: .zero, size: area.size)
        line.fillColor = nil; line.strokeColor = accent.withAlphaComponent(0.5).cgColor; line.lineWidth = u * 0.008; line.lineCap = .round
        g.addSublayer(line)
        var x = (area.width - total) / 2
        var items: [(l: CALayer, x: CGFloat)] = []
        for i in words.indices {
            let t = txt(words[i], size, .white, weight: .semibold)
            g.addSublayer(t.l)
            items.append((t.l, x + t.w / 2)); x += t.w + size * 0.3
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0.3; a.toValue = 1; a.duration = 0.3
            a.beginTime = born + start(i); a.fillMode = .backwards
            t.l.add(a, forKey: "lit")
        }
        ribbon = (line, items)
        updateRibbon(0.1)
    }

    private func updateRibbon(_ level: CGFloat) {
        guard let r = ribbon else { return }
        phase += lively ? 0.06 : 0.03
        let amp = u * (0.025 + 0.2 * min(level, 0.6)) * (lively ? 1 : 0.6)
        func y(_ x: CGFloat) -> CGFloat { u * 0.55 + amp * sin(x / area.width * 2 * .pi * 1.3 + phase) }
        let p = CGMutablePath()
        for k in 0...48 { let x = area.width * CGFloat(k) / 48; if k == 0 { p.move(to: CGPoint(x: x, y: y(x))) } else { p.addLine(to: CGPoint(x: x, y: y(x))) } }
        r.line.path = p
        for it in r.items {
            it.l.position = CGPoint(x: it.x, y: y(it.x) + u * 0.07)
            let slope = (y(it.x + 4) - y(it.x - 4)) / 8
            it.l.transform = CATransform3DMakeRotation(atan(slope) * 0.8, 0, 0, 1)
        }
    }

    /// Spectrum from the audio tap, 0...1 per band: drives the ribbon.
    func audio(_ levels: [CGFloat]) {
        guard !reduce else { return }
        if curLook == .equalizer && !levels.isEmpty {
            for (index, bar) in spectrumBars.enumerated() {
                if bar.animation(forKey: "strokeEnd") != nil { bar.removeAnimation(forKey: "strokeEnd") }
                let band = index * levels.count / spectrumBars.count
                let target = 0.1 + min(0.9, max(0, levels[band])*1.4)
                bar.strokeEnd += (target-bar.strokeEnd) * (target > bar.strokeEnd ? 0.42 : 0.14)
            }
        }
        guard curLook == .ribbon, ribbon != nil else { return }
        let mean = levels.isEmpty ? 0.1 : levels.reduce(0, +) / CGFloat(levels.count)
        ribbonEnergy += (mean-ribbonEnergy) * (mean > ribbonEnergy ? 0.32 : 0.12)
        updateRibbon(ribbonEnergy)
    }

    /// An airport split-flap board: every character has its own tile that flips over to show the letter.
    private func buildFlap(_ g: CALayer) {
        var persp = CATransform3DIdentity
        persp.m34 = -1 / 900
        g.sublayerTransform = persp
        var tileW = u * 0.075
        var rows: [[(i: Int, col: Int)]] = [[]]
        var cols = 8
        for _ in 0..<3 {
            cols = max(8, Int(area.width * 0.9 / (tileW * 1.12)))
            rows = [[]]
            var col = 0
            for i in words.indices {
                let len = min(words[i].count, cols)
                if col > 0 && col + 1 + len > cols { rows.append([]); col = 0 }
                if col > 0 { col += 1 }
                rows[rows.count - 1].append((i, col)); col += len
            }
            if rows.count <= 4 { break }
            tileW *= 0.75
        }
        let tileH = tileW * 1.45, gap = tileW * 0.12
        let boardW = CGFloat(cols) * (tileW + gap) - gap
        let x0 = (area.width - boardW) / 2 + tileW / 2
        func center(_ r: Int, _ c: Int) -> CGPoint {
            CGPoint(x: x0 + CGFloat(c) * (tileW + gap), y: area.height * 0.55 + (CGFloat(rows.count) / 2 - CGFloat(r) - 0.5) * (tileH + gap))
        }
        for r in rows.indices {
            for c in 0..<cols {
                let tile = CALayer()
                tile.bounds = CGRect(x: 0, y: 0, width: tileW, height: tileH); tile.position = center(r, c)
                tile.backgroundColor = NSColor(white: 0.11, alpha: 0.92).cgColor; tile.cornerRadius = tileW * 0.12
                let split = CALayer()
                split.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
                split.frame = CGRect(x: 0, y: tileH / 2 - 1, width: tileW, height: 2)
                tile.addSublayer(split)
                g.addSublayer(tile)
            }
        }
        for (r, row) in rows.enumerated() {
            for (i, c0) in row {
                for (k, ch) in words[i].prefix(cols).enumerated() {
                    let t = txt(String(ch).uppercased(), tileH * 0.6, tone(srgbRed: 1, green: 0.93, blue: 0.7, alpha: 1), weight: .bold, mono: true)
                    place(t, center(r, c0 + k).x, center(r, c0 + k).y, in: g)
                    let ts = start(i) + Double(k) * 0.03
                    appear(t.l, ts)
                    if !reduce {
                        let f = CABasicAnimation(keyPath: "transform.rotation.x")
                        f.fromValue = Double.pi / 2; f.toValue = 0; f.duration = 0.22; f.beginTime = born + ts; f.fillMode = .backwards
                        f.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        t.l.add(f, forKey: "flip")
                    }
                }
            }
        }
    }

    /// Written in ink on warm tones: each word is drawn left to right as it is sung, earlier lines fade above.
    private func buildLetter(_ g: CALayer, _ history: [String]) {
        let cream = tone(srgbRed: 1, green: 0.95, blue: 0.84, alpha: 1)
        let n = words.joined(separator: " ").utf16.count
        let f = flowFit(u * (n <= 20 ? 0.12 : n <= 40 ? 0.095 : 0.075), maxW: area.width * 0.8, maxH: u * 0.5, lineK: 1.25)
        let cy = u * 0.5
        let spots = flowSpots(f, centerY: cy)
        let x0 = (area.width - (f.rowW.max() ?? 0)) / 2
        let hs = u * 0.055, pitch = hs * 1.5
        for (k, line) in history.suffix(3).reversed().enumerated() {
            let t = txt(line, fit(line, hs, maxW: area.width * 0.8), cream.withAlphaComponent(0.34 - 0.08 * CGFloat(k)))
            place(t, x0 + t.w / 2, cy + f.block / 2 + pitch * CGFloat(k + 1), in: g)
        }
        for i in words.indices {
            let t = txt(words[i], f.size, cream)
            place(t, spots[i].x, spots[i].y, in: g)
            wipe(t.l, at: start(i), dur: spoken(i, chars: words[i].count))
        }
    }

    /// Words behind a misted window: a soft blurred copy, cleared to sharp as each is sung, with a droplet running down.
    private func buildFog(_ g: CALayer) {
        let f = flowFit(u * 0.16, maxW: area.width * 0.84, maxH: u * 0.6, weight: .semibold, lineK: 1.15)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: area.height * 0.55)
        for i in words.indices {
            let fogged = txt(words[i], f.size, NSColor.white.withAlphaComponent(0.5), weight: .semibold)
            if let b = CIFilter(name: "CIGaussianBlur") { b.setValue(Double(f.size) * 0.1, forKey: kCIInputRadiusKey); fogged.l.filters = [b] }
            place(fogged, spots[i].x, spots[i].y, in: g)
            let clear = txt(words[i], f.size, .white, weight: .semibold)
            place(clear, spots[i].x, spots[i].y, in: g)
            wipe(clear.l, at: start(i), dur: max(0.3, spoken(i, chars: words[i].count)))
        }
    }

    /// Each word floats up inside a soft bubble and fades out near the top.
    private func buildBubbles(_ g: CALayer) {
        let n = words.count
        for i in words.indices where !done(i) {
            let s = start(i)
            let t = txt(words[i], fit(words[i], u * 0.085, maxW: area.width * 0.3, weight: .semibold), .white, weight: .semibold)
            let d = max(t.w, t.h) * 1.55
            let b = CALayer()
            b.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            let orb = CAGradientLayer()
            orb.type = .radial; orb.startPoint = CGPoint(x: 0.5, y: 0.5); orb.endPoint = CGPoint(x: 1, y: 1)
            orb.colors = [NSColor.white.withAlphaComponent(0.03).cgColor, NSColor.white.withAlphaComponent(0.26).cgColor]
            orb.frame = b.bounds; orb.cornerRadius = d / 2
            orb.borderColor = NSColor.white.withAlphaComponent(0.4).cgColor; orb.borderWidth = 1.2
            b.addSublayer(orb)
            let shine = CALayer()
            shine.backgroundColor = NSColor.white.withAlphaComponent(0.5).cgColor
            shine.bounds = CGRect(x: 0, y: 0, width: d * 0.22, height: d * 0.12); shine.cornerRadius = d * 0.06
            shine.position = CGPoint(x: d * 0.3, y: d * 0.74)
            b.addSublayer(shine)
            t.l.position = CGPoint(x: d / 2, y: d / 2)
            b.addSublayer(t.l)
            let fx = n == 1 ? 0.5 : 0.14 + 0.72 * CGFloat(i) / CGFloat(n - 1)
            let x = area.width * fx + CGFloat.random(in: -0.04...0.04) * u
            b.opacity = 0
            g.addSublayer(b)
            if lively {
                b.position = CGPoint(x: x, y: area.height * 0.22)
                let rise = CAKeyframeAnimation(keyPath: "position")
                rise.values = (0...6).map { k in
                    let f = CGFloat(k) / 6
                    return NSValue(point: CGPoint(x: x + sin(f * 2 * .pi) * u * 0.03, y: area.height * (0.22 + 0.72 * f)))
                }
                let op = CAKeyframeAnimation(keyPath: "opacity"); op.values = [0.0, 1.0, 1.0, 0.0]; op.keyTimes = [0, 0.08, 0.8, 1]
                let grp = CAAnimationGroup()
                grp.animations = [rise, op]; grp.duration = 5.5; grp.beginTime = born + s
                b.add(grp, forKey: "float")
            } else {
                b.position = CGPoint(x: x, y: area.height * (0.4 + 0.3 * CGFloat(i % 2)))
                window(b, s, end(i))
            }
        }
    }

    /// Text drawn small without smoothing and scaled up with hard pixels, for the arcade look.
    private func pixel(_ s: String, _ size: CGFloat, _ color: NSColor) -> (l: CALayer, w: CGFloat, h: CGFloat) {
        let px = max(2, (size / 14).rounded())
        let a = NSAttributedString(string: s, attributes: [.font: NSFont.monospacedSystemFont(ofSize: max(8, size / px), weight: .heavy), .foregroundColor: color])
        let sz = a.size()
        let w = Int(ceil(sz.width)) + 2, h = Int(ceil(sz.height)) + 2
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setShouldAntialias(false); ctx.setAllowsFontSmoothing(false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        a.draw(at: NSPoint(x: 1, y: 1))
        NSGraphicsContext.restoreGraphicsState()
        let l = CALayer()
        l.contents = ctx.makeImage(); l.magnificationFilter = .nearest; l.minificationFilter = .nearest
        l.bounds = CGRect(x: 0, y: 0, width: CGFloat(w) * px, height: CGFloat(h) * px)
        return (l, l.bounds.width, l.bounds.height)
    }

    /// Chunky pixel type on a starfield with a score counter that ticks up for every word.
    private func buildArcade(_ g: CALayer, _ next: String) {
        let cols = [tone(srgbRed: 0.3, green: 1, blue: 0.5, alpha: 1), tone(srgbRed: 1, green: 0.3, blue: 0.9, alpha: 1),
                    tone(srgbRed: 0.3, green: 0.9, blue: 1, alpha: 1), tone(srgbRed: 1, green: 0.9, blue: 0.3, alpha: 1)]
        let size = u * 0.045, m = u * 0.045
        let left = insets.left + m, right = area.width - insets.right - m, top = area.height - insets.top - m
        if score.song != LyricStage.title { score = (LyricStage.title, 0, 0) }
        if !quiet { score.before += score.line; score.line = words.count }  // the score carries on from line to line
        let hi = pixel(String(format: "HI %06d", max(123, score.before + score.line) * 100), size, NSColor.white.withAlphaComponent(0.6))
        hi.l.position = CGPoint(x: right - hi.w / 2, y: top - hi.h / 2); hud.addSublayer(hi.l)
        let up = pixel("1UP", size, cols[3])
        up.l.position = CGPoint(x: (left + right) / 2, y: top - up.h / 2); hud.addSublayer(up.l)
        hudPad = (hi.h, 0)
        if lively {
            let b = CAKeyframeAnimation(keyPath: "opacity"); b.values = [1.0, 0.0]; b.calculationMode = .discrete; b.duration = 1.0; b.repeatCount = .infinity
            up.l.add(b, forKey: "blink")
        }
        for i in words.indices {
            let s = start(i), e = end(i)
            let tally = pixel(String(format: "SCORE %06d", (score.before + i + 1) * 100), size, .white)
            tally.l.position = CGPoint(x: left + tally.w / 2, y: top - tally.h / 2)
            hud.addSublayer(tally.l); window(tally.l, i == 0 ? 0 : s, e)
            guard !done(i) else { continue }
            let t = pixel(words[i].uppercased(), fit(words[i], u * 0.24, maxW: area.width * 0.86, weight: .heavy), cols[i % cols.count])
            t.l.name = "pixelWord"
            t.l.position = CGPoint(x: area.width / 2, y: area.height * 0.55)
            g.addSublayer(t.l); window(t.l, s, e, flicker: true)
        }
        if !next.isEmpty {
            let t = pixel("NEXT " + next.uppercased(), u * 0.04, NSColor.white.withAlphaComponent(mode == .wallpaper ? 0.7 : 0.35))
            let k = min(1, (right - left) / t.w)
            t.l.transform = CATransform3DMakeScale(k, k, 1)
            t.l.position = CGPoint(x: (left + right) / 2, y: insets.bottom + m + t.h * k / 2)
            t.l.name = "next"
            hud.addSublayer(t.l); hudPad.bottom = t.h * k
        }
    }

    /// Sung words become stars in a night sky and are joined by a drawn line, like a constellation.
    private func buildStars(_ g: CALayer) {
        let n = words.count
        if n > 12 {
            let f = flowFit(u*0.09, maxW: area.width*0.78, maxH: u*0.58, weight: .bold, lineK: 1.48)
            let spots = flowSpots(f, centerX: area.width/2, centerY: u*0.56)
            dimLit(g, f, spots, glow: accent)
            for i in words.indices {
                let r = f.size*0.054
                let dot = panel(CGRect(x: spots[i].x-r, y: spots[i].y+f.size*0.62, width: r*2, height: r*2),
                                lighter(accent), radius: r, in: g)
                appear(dot, start(i))
            }
            return
        }
        let heights: [CGFloat] = [0.66, 0.46, 0.72, 0.4, 0.62, 0.5]
        let pts = (0..<n).map { i -> CGPoint in
            let fx = n == 1 ? 0.5 : 0.12 + 0.76 * CGFloat(i) / CGFloat(n - 1)
            return CGPoint(x: area.width * fx, y: u * (heights[i % 6] + 0.025*sin(CGFloat(i+phraseIndex)*2.3)))
        }
        for i in words.indices {
            let s = start(i)
            if i > 0 {
                let line = CAShapeLayer(), p = CGMutablePath()
                p.move(to: pts[i - 1]); p.addLine(to: pts[i])
                line.path = p; line.strokeColor = NSColor.white.withAlphaComponent(0.4).cgColor; line.lineWidth = u * 0.0018; line.fillColor = nil
                g.addSublayer(line)
                let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.toValue = 1; a.duration = 0.5; a.beginTime = born + s; a.fillMode = .backwards
                if !reduce { line.add(a, forKey: "draw") }
            }
            let star = CAGradientLayer()
            star.type = .radial; star.startPoint = CGPoint(x: 0.5, y: 0.5); star.endPoint = CGPoint(x: 1, y: 1)
            star.colors = [NSColor.white.cgColor, accent.withAlphaComponent(0.5).cgColor, NSColor.clear.cgColor]
            star.locations = [0, 0.3, 1]
            star.bounds = CGRect(x: 0, y: 0, width: u * 0.1, height: u * 0.1); star.position = pts[i]
            g.addSublayer(star); appear(star, s)
            spring(star, "transform.scale", from: 0.2, to: 1, at: s, damping: 12, stiffness: 160)
            let t = txt(words[i], fit(words[i], u * 0.06, maxW: area.width * min(0.2, 1.32/CGFloat(n)), weight: .medium), NSColor.white.withAlphaComponent(0.9), weight: .medium)
            place(t, pts[i].x, pts[i].y + (i % 2 == 0 ? -1 : 1) * u * 0.09, in: g); appear(t.l, s)
        }
    }

    /// Every word dim, lighting up (with an optional glow) as it is sung.
    private func dimLit(_ g: CALayer, _ f: Flow, _ spots: [CGPoint], dim: CGFloat = 0.35, weight: NSFont.Weight = .bold, glow: NSColor? = nil) {
        for i in words.indices {
            let base = txt(words[i], f.size, NSColor.white.withAlphaComponent(dim), weight: weight)
            place(base, spots[i].x, spots[i].y, in: g)
            let hi = txt(words[i], f.size, .white, weight: weight)
            if let glow { hi.l.shadowColor = glow.cgColor; hi.l.shadowOpacity = 0.8; hi.l.shadowRadius = f.size * 0.22; hi.l.shadowOffset = .zero }
            place(hi, spots[i].x, spots[i].y, in: g); appear(hi.l, start(i))
        }
    }

    /// Slow curtains of light drift behind the words (the ribbons live in the backdrop).
    private func buildAurora(_ g: CALayer) {
        let f = flowFit(u * 0.15, maxW: area.width * 0.82, maxH: u * 0.55, weight: .bold, lineK: 1.15)
        dimLit(g, f, flowSpots(f, centerX: area.width / 2, centerY: area.height * 0.55), glow: accent)
    }

    /// Each sung word blooms like a drop of ink in water.
    private func buildInk(_ g: CALayer) {
        let f = flowFit(u * 0.15, maxW: area.width * 0.82, maxH: u * 0.55, weight: .bold, lineK: 1.15)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: area.height * 0.55)
        let cols = palette + popBase
        for i in words.indices {
            let col = lighter(cols[i % cols.count])
            let t = txt(words[i], f.size, .white, weight: .bold)
            t.l.shadowColor = col.cgColor; t.l.shadowOpacity = 0.7; t.l.shadowRadius = f.size * 0.25; t.l.shadowOffset = .zero
            if !reduce && !done(i) {
                let d = max(f.widths[i], f.size) * 2.4
                let blob = CAGradientLayer()
                blob.type = .radial; blob.startPoint = CGPoint(x: 0.5, y: 0.5); blob.endPoint = CGPoint(x: 1, y: 1)
                blob.colors = [col.withAlphaComponent(0.55).cgColor, col.withAlphaComponent(0).cgColor]
                blob.bounds = CGRect(x: 0, y: 0, width: d, height: d); blob.position = spots[i]; blob.opacity = 0
                g.addSublayer(blob)
                let sc = CABasicAnimation(keyPath: "transform.scale"); sc.fromValue = 0.3; sc.toValue = 1.2
                sc.timingFunction = CAMediaTimingFunction(name: .easeOut)
                let op = CAKeyframeAnimation(keyPath: "opacity"); op.values = [0.0, 0.8, 0.0]; op.keyTimes = [0, 0.25, 1]
                let grp = CAAnimationGroup()
                grp.animations = [sc, op]; grp.duration = 2.2; grp.beginTime = born + start(i)
                blob.add(grp, forKey: "bloom")
            }
            place(t, spots[i].x, spots[i].y, in: g); appear(t.l, start(i))
        }
    }

    /// Layers of cut paper with soft shadows (in the backdrop); the words sit on the front sheet.
    private func buildPaperCut(_ g: CALayer) {
        let f = flowFit(u * 0.15, maxW: area.width * 0.8, maxH: u * 0.5, weight: .heavy, lineK: 1.12)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: area.height * 0.56)
        for i in words.indices {
            let t = txt(words[i], f.size, .white)
            t.l.shadowColor = NSColor.black.cgColor; t.l.shadowOpacity = 0.5; t.l.shadowRadius = u * 0.012; t.l.shadowOffset = CGSize(width: 0, height: -u * 0.012)
            place(t, spots[i].x, spots[i].y, in: g); appear(t.l, start(i))
            spring(t.l, "transform.scale", from: 0.9, to: 1, at: start(i), damping: 14, stiffness: 200)
        }
    }

    /// Each word sits in its own warm blob (the lamp itself is in the backdrop).
    private func buildLava(_ g: CALayer) {
        let f = flowFit(u * 0.15, maxW: area.width * 0.8, maxH: u * 0.55, weight: .bold, lineK: 1.15)
        let spots = flowSpots(f, centerX: area.width / 2, centerY: area.height * 0.55)
        let cols = [accent, songColor(NSColor.systemOrange), songColor(NSColor.systemPink), songColor(NSColor.systemPurple)]
        for i in words.indices {
            let d = max(f.widths[i], f.size) * 2.1
            let blob = CAGradientLayer()
            blob.type = .radial; blob.startPoint = CGPoint(x: 0.5, y: 0.5); blob.endPoint = CGPoint(x: 1, y: 1)
            let c = cols[i % cols.count]
            blob.colors = [c.withAlphaComponent(0.6).cgColor, c.withAlphaComponent(0).cgColor]
            blob.bounds = CGRect(x: 0, y: 0, width: d, height: d); blob.position = spots[i]
            g.addSublayer(blob); appear(blob, start(i))
            spring(blob, "transform.scale", from: 0.6, to: 1, at: start(i), damping: 12, stiffness: 120)
        }
        dimLit(g, f, spots, dim: 0.3)
    }

    /// A neon shop sign on a wall: a glowing frame, every word an unlit tube until it is sung.
    private func buildNeonSign(_ g: CALayer) {
        let f = flowFit(u * 0.14, maxW: area.width * 0.7, maxH: u * 0.42, weight: .bold, lineK: 1.2)
        let cx = area.width / 2, cy = area.height * 0.56
        let spots = flowSpots(f, centerX: cx, centerY: cy)
        let bw = (f.rowW.max() ?? 0) + f.size * 1.2, bh = f.block + f.size * 1.0
        let rect = CGRect(x: cx - bw / 2, y: cy - bh / 2, width: bw, height: bh)
        for dx in [bw * 0.28, bw * 0.72] {
            let wire = CAShapeLayer(), wp = CGMutablePath()
            wp.move(to: CGPoint(x: rect.minX + dx, y: rect.maxY)); wp.addLine(to: CGPoint(x: rect.minX + dx, y: area.height * 2))
            wire.path = wp; wire.strokeColor = NSColor.white.withAlphaComponent(0.25).cgColor; wire.lineWidth = u * 0.004
            g.addSublayer(wire)
        }
        let frame = CAShapeLayer()
        _ = panel(rect, .clear, radius: 0, in: g).name = "ornament"
        frame.path = CGPath(roundedRect: rect, cornerWidth: f.size * 0.35, cornerHeight: f.size * 0.35, transform: nil)
        frame.fillColor = nil; frame.strokeColor = accent.cgColor; frame.lineWidth = u * 0.01
        frame.shadowColor = accent.cgColor; frame.shadowOpacity = 1; frame.shadowRadius = u * 0.04; frame.shadowOffset = .zero
        g.addSublayer(frame)
        for i in words.indices {
            let col = i % 2 == 0 ? accent : second(.systemCyan)
            let off = txt(words[i], f.size, .clear, weight: .bold, outline: col.withAlphaComponent(0.25), outlineWidth: 3)
            place(off, spots[i].x, spots[i].y, in: g)
            let glow = txt(words[i], f.size, .clear, weight: .bold, outline: col, outlineWidth: 4)
            glow.l.shadowColor = col.cgColor; glow.l.shadowOpacity = 1; glow.l.shadowRadius = u * 0.035; glow.l.shadowOffset = .zero
            place(glow, spots[i].x, spots[i].y, in: g); appear(glow.l, start(i))
            let core = txt(words[i], f.size, .clear, weight: .bold, outline: NSColor.white.withAlphaComponent(0.95), outlineWidth: 1.2)
            place(core, spots[i].x, spots[i].y, in: g); appear(core.l, start(i))
        }
    }

    /// Chalk on a blackboard: words are written stroke by stroke, earlier lines are smudged above, a dashed underline is drawn.
    private func buildChalk(_ g: CALayer, _ history: [String]) {
        let chalkCol = NSColor(white: 0.95, alpha: 0.95)
        let n = words.joined(separator: " ").utf16.count
        let f = flowFit(u * (n <= 20 ? 0.12 : n <= 40 ? 0.095 : 0.075), maxW: area.width * 0.8, maxH: u * 0.5, lineK: 1.3)
        let cy = u * 0.52
        let spots = flowSpots(f, centerX: area.width / 2, centerY: cy)
        let hs = u * 0.05
        for (k, line) in history.suffix(2).reversed().enumerated() {
            let t = txt(line, fit(line, hs, maxW: area.width * 0.8), chalkCol.withAlphaComponent(0.2 - 0.06 * CGFloat(k)))
            place(t, area.width / 2, cy + f.block / 2 + hs * 1.6 * CGFloat(k + 1) + hs * 0.6, in: g)
        }
        for i in words.indices {
            let t = txt(words[i], f.size, chalkCol)
            place(t, spots[i].x, spots[i].y, in: g)
            wipe(t.l, at: start(i), dur: spoken(i, chars: words[i].count))
        }
        let w = (f.rowW.max() ?? 0), y = cy - f.block / 2 - f.size * 0.1
        let line = CAShapeLayer(), p = CGMutablePath()
        p.move(to: CGPoint(x: (area.width - w) / 2, y: y)); p.addQuadCurve(to: CGPoint(x: (area.width + w) / 2, y: y - u * 0.005), control: CGPoint(x: area.width / 2, y: y + u * 0.01))
        line.path = p; line.strokeColor = chalkCol.withAlphaComponent(0.6).cgColor; line.lineWidth = u * 0.006; line.fillColor = nil; line.lineDashPattern = [NSNumber(value: Double(u) * 0.03), NSNumber(value: Double(u) * 0.01)]
        g.addSublayer(line)
        let a = CABasicAnimation(keyPath: "strokeEnd"); a.fromValue = 0; a.toValue = 1; a.duration = max(0.4, d[words.count] - start(0)); a.beginTime = born + start(0); a.fillMode = .backwards
        line.add(a, forKey: "underline")
    }

    /// Words become notes on a staff, each at a pitch picked from its letters; the word is written underneath.
    private func buildSheet(_ g: CALayer) {
        let n = words.count
        let gap = u * 0.045, top = u * 0.66, bottom = top - 4 * gap
        let x0 = area.width * 0.16, x1 = area.width * 0.92
        let staff = CAShapeLayer(), sp = CGMutablePath()
        for k in 0..<5 { let y = top - CGFloat(k) * gap; sp.move(to: CGPoint(x: area.width * 0.05, y: y)); sp.addLine(to: CGPoint(x: area.width * 0.95, y: y)) }
        staff.path = sp; staff.strokeColor = NSColor.white.withAlphaComponent(0.35).cgColor; staff.lineWidth = 1.5
        g.addSublayer(staff)
        let clef = txt("\u{1D11E}", u * 0.2, NSColor.white.withAlphaComponent(0.8), weight: .regular)
        place(clef, area.width * 0.09, (top + bottom) / 2, in: g)
        for i in words.indices {
            let x = n == 1 ? (x0 + x1) / 2 : x0 + (x1 - x0) * CGFloat(i) / CGFloat(n - 1)
            let step = words[i].unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 997 } % 8
            let y = bottom + CGFloat(step) * gap / 2
            let note = CALayer()
            note.position = CGPoint(x: x, y: y)
            let head = CALayer()
            head.bounds = CGRect(x: 0, y: 0, width: gap * 1.3, height: gap * 0.9); head.cornerRadius = gap * 0.45
            head.backgroundColor = NSColor.white.cgColor
            head.transform = CATransform3DMakeRotation(0.35, 0, 0, 1)
            note.addSublayer(head)
            let stem = CALayer()
            stem.backgroundColor = NSColor.white.cgColor
            stem.frame = CGRect(x: gap * 0.58, y: 0, width: 2, height: gap * 3.2)
            note.addSublayer(stem)
            g.addSublayer(note); appear(note, start(i))
            spring(note, "transform.scale", from: 0.6, to: 1, at: start(i), damping: 12, stiffness: 200)
            if !done(i) {
                let hot = CALayer()
                hot.bounds = CGRect(x: 0, y: 0, width: gap * 2.4, height: gap * 2.4); hot.cornerRadius = gap * 1.2
                hot.backgroundColor = accent.withAlphaComponent(0.4).cgColor; hot.position = CGPoint(x: x, y: y)
                g.insertSublayer(hot, below: note); window(hot, start(i), end(i))
            }
            let spacing = (x1 - x0) / CGFloat(max(n - 1, 1))
            let t = txt(words[i], fit(words[i], u * 0.055, maxW: max(spacing * 0.95, u * 0.12), weight: .medium), NSColor.white.withAlphaComponent(0.9), weight: .medium)
            place(t, x, bottom - gap * 2.2, in: g); appear(t.l, start(i))
        }
    }

    // MARK: wallpaper-native looks
    // Classic's language: rounded heavy type, a soft shadow, the wallpaper kept visible, one accent highlighter on the key word,
    // words filled left to right as they are sung. "Full screen" only means bigger type over a thin veil of the wallpaper.

    /// The word that takes the accent and the highlighter: the longest one, when it has four or more letters (never in CJK lines).
    /// Classic moves its lines around the screen, and so do the core looks: each line takes a zone (a corner, a side, the top,
    /// the bottom or the middle), never the one the last line used. The line is built for the whole area, then scaled and moved.
    private static let zones: [(x: CGFloat, y: CGFloat, s: CGFloat)] = [
        (0.5, 0.56, 1.0), (0.31, 0.74, 0.62), (0.69, 0.74, 0.62), (0.31, 0.43, 0.62), (0.69, 0.43, 0.62),
        (0.31, 0.56, 0.62), (0.69, 0.56, 0.62), (0.5, 0.78, 0.7), (0.5, 0.45, 0.7)]
    private var zone = 0
    /// Moves a built line to its zone and gives it a warp like Classic's: a tilt, a slant, or a squash or stretch. Flat transforms only:
    /// a perspective (m34) on a line group tears the real window in half (the stage already has one for Classic's 3D flip).
    /// `k` is how far it goes (1 = the whole zone move and shrink); a `wide` look only moves up and down. A rebuild for a clock correction keeps both.
    private func applyZone(_ g: CALayer, k: CGFloat, wide: Bool, warped: Bool) {
        if !quiet {
            var z = zone
            while z == zone { z = Int.random(in: 0..<4) == 0 ? 0 : Int.random(in: 1..<Self.zones.count) }
            zone = z
            let sign: CGFloat = Bool.random() ? 1 : -1
            let kinds: [(Int, CGFloat)] = [(0, 0), (1, CGFloat.random(in: 0.045...0.1) * sign), (1, CGFloat.random(in: 0.045...0.1) * sign)]  // tilts only: slants and squashes made the type look stretched
            warp = warped ? kinds.randomElement()! : (0, 0)
            if let f = ProcessInfo.processInfo.environment["HUSS_WARP"].flatMap({ Int($0) }), warped { warp = (f, f == 1 ? 0.08 : f == 2 ? 0.2 : f == 3 ? 0.22 : 0) }  // test hook: force a warp kind
        }
        let zn = Self.zones[zone]
        let sc = wide ? 1 : 1 - (1 - zn.s) * k
        var t = CATransform3DConcat(g.transform, CATransform3DMakeScale(sc, sc, 1))
        switch warp.kind {
        case 1: t = CATransform3DConcat(t, CATransform3DMakeRotation(warp.amt, 0, 0, 1))
        case 2:  // a slant
            var shear = CATransform3DIdentity
            shear.m21 = warp.amt
            t = CATransform3DConcat(t, shear)
        case 3:  // squashed wide, or stretched tall
            t = CATransform3DConcat(t, CATransform3DMakeScale(1 + warp.amt * 0.5, 1 - warp.amt * 0.4, 1))
        default: break
        }
        g.transform = t
        g.position = CGPoint(x: g.position.x + (wide ? 0 : (zn.x - 0.5) * k * area.width), y: g.position.y + (zn.y - 0.56) * k * area.height)
    }

    /// Bends the words of a line along one of Classic's shapes (straight, arch, dip, wave, diagonal), each word turned to follow it.
    private func bend() {
        guard !wordBoxes.isEmpty else { return }
        if !quiet { bendShape = Int.random(in: 0..<6) }
        let amp = u * 0.07, hw = area.width / 2, shape = bendShape
        func f(_ x: CGFloat) -> CGFloat {  // x from -1 to 1
            switch shape {
            case 2: return amp * (1 - x * x)
            case 3: return -amp * (1 - x * x)
            case 4: return amp * 0.7 * sin(x * .pi * 1.5)
            case 5: return amp * x
            default: return 0
            }
        }
        for l in wordBoxes {
            let x = min(max((l.position.x - hw) / hw, -1), 1), e: CGFloat = 0.02
            let slope = (f(x + e) - f(x - e)) / (2 * e * hw)
            l.position.y += f(x)
            l.transform = CATransform3DConcat(l.transform, CATransform3DMakeRotation(atan(slope), 0, 0, 1))
        }
    }

    private func keyWord() -> Int? {
        guard let i = words.indices.max(by: { words[$0].count < words[$1].count }),
              words[i].filter({ $0.isLetter }).count >= 4 else { return nil }
        return i
    }

    /// Speed ramp for one word: it whips in from the side at full speed, brakes hard into slow motion, then creeps larger for as
    /// long as the word is held (a long held note gets a long slow-mo), with two fading copies smeared behind it while it moves.
    private func speedRamp(_ g: CALayer, _ outer: CALayer, _ inner: CALayer, _ i: Int, size: CGFloat, p: CGPoint, tilt: CGFloat, col: NSColor) {
        let s0 = start(i), hold = min(max(end(i) - s0, 0.3), 3.0)
        let from = (i % 2 == 0 ? -1 : 1) * area.width * 0.5
        func whip() -> CABasicAnimation {
            let a = CABasicAnimation(keyPath: "position.x"); a.isAdditive = true; a.fromValue = from; a.toValue = 0
            a.duration = 0.5 / rate; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.04, 0.95, 0.12, 1)
            return a
        }
        appear(outer, s0)
        let w = whip(); w.beginTime = born + s0; w.fillMode = .backwards
        outer.add(w, forKey: "whip")
        for (k, alpha) in [(1, CGFloat(0.35)), (2, CGFloat(0.18))] {
            let ghost = txt(words[i], size, col.withAlphaComponent(alpha))
            ghost.l.position = p; ghost.l.opacity = 0
            ghost.l.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
            g.insertSublayer(ghost.l, below: outer)
            let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0.0, 1.0, 1.0, 0.0]; fade.keyTimes = [0, 0.04, 0.5, 1]
            let grp = CAAnimationGroup(); grp.animations = [whip(), fade]
            grp.duration = 0.5 / rate; grp.beginTime = born + s0 + 0.03 * Double(k); grp.fillMode = .backwards
            ghost.l.add(grp, forKey: "smear")
        }
        let creep = CABasicAnimation(keyPath: "transform.scale"); creep.fromValue = 1; creep.toValue = 1 + min(0.1, 0.04 * hold)
        creep.duration = max(0.2, hold - 0.4); creep.beginTime = born + s0 + 0.4
        creep.fillMode = .both; creep.isRemovedOnCompletion = false
        inner.add(creep, forKey: "creep")
    }

    /// A highlighter that grows from its left edge.
    private func grow(_ l: CALayer, at s: Double, dur: Double) {
        let a = CABasicAnimation(keyPath: "transform.scale.x")
        a.fromValue = 0; a.toValue = 1; a.duration = max(0.15, dur); a.beginTime = born + s; a.fillMode = .backwards
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.add(a, forKey: "grow")
    }

    /// One word drawn like the classic look: a dim copy always there, a bright copy swept in left to right while it is sung,
    /// and a highlighter growing underneath (`key` also gives it the accent colour). Returns the outer layer, which is
    /// positioned and tilted; `pop` springs the inside in at the word's start.
    @discardableResult
    private func sungWord(_ g: CALayer, _ i: Int, size: CGFloat, at p: CGPoint, tilt: CGFloat = 0, key: Bool = false, mark: Bool? = nil,
                          dim: CGFloat = 0.3, pop: Bool = false, reveal: Bool = false, bump: Bool = false, ramp: Bool = false,
                          tint: NSColor? = nil, markTone: NSColor? = nil) -> CALayer {
        let echo = !key && isEcho(i)  // the last word of the line takes the song's second tone
        let col = tint ?? (key ? lighter(accent) : echo ? lighter(accent2) : NSColor.white)
        let dimCol = tint != nil || key || echo ? col : (NSColor.white.blended(withFraction: 0.2, of: accent) ?? .white)
        let shade = accent.blended(withFraction: 0.7, of: .black) ?? .black
        let rim = NSColor.black.withAlphaComponent(0.3)
        let base = txt(words[i], size, dimCol.withAlphaComponent(dim), outline: rim, outlineWidth: -2)
        let lit = txt(words[i], size, col, outline: rim, outlineWidth: -2)
        let outer = CALayer()
        outer.bounds = CGRect(x: 0, y: 0, width: lit.w, height: lit.h); outer.position = p
        outer.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
        let inner = CALayer()
        inner.frame = outer.bounds
        outer.addSublayer(inner)
        let sung = done(i)
        let fillTime = spoken(i, chars: words[i].count)
        if mark ?? key {
            let hl = CALayer()
            hl.anchorPoint = CGPoint(x: 0, y: 0.5)
            hl.bounds = CGRect(x: 0, y: 0, width: lit.w, height: size * 0.6)
            hl.position = CGPoint(x: 0, y: lit.h * 0.42)
            hl.backgroundColor = (markTone ?? accent).withAlphaComponent(0.4).cgColor; hl.cornerRadius = size * 0.14
            inner.addSublayer(hl)
            if !sung { grow(hl, at: start(i), dur: fillTime) }
        }
        for t in [base, lit] {
            t.l.shadowColor = shade.cgColor; t.l.shadowOpacity = 0.55; t.l.shadowRadius = size * 0.05
            t.l.shadowOffset = CGSize(width: 0, height: -size * 0.025)
            t.l.position = CGPoint(x: lit.w / 2, y: lit.h / 2)
            inner.addSublayer(t.l)
        }
        if !sung { wipe(lit.l, at: start(i), dur: fillTime) }
        if pop && !sung { spring(inner, "transform.scale", from: 1.2, to: 1, at: start(i), damping: 12, stiffness: 220) }
        if reveal && !sung {  // the word climbs out from behind its own bottom edge
            outer.masksToBounds = true
            let a = CABasicAnimation(keyPath: "position.y"); a.isAdditive = true; a.fromValue = -lit.h; a.toValue = 0; a.duration = 0.28
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1); a.beginTime = born + start(i); a.fillMode = .backwards
            inner.add(a, forKey: "rise")
        }
        if bump && !sung && !reduce {  // swells a little while it is sung
            let a = CAKeyframeAnimation(keyPath: "transform.scale"); a.values = [1.0, 1.14, 1.0]; a.keyTimes = [0, 0.3, 1]
            a.duration = max(0.35, fillTime + 0.2); a.beginTime = born + start(i); a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            inner.add(a, forKey: "bump")
        }
        g.addSublayer(outer)
        wordBoxes.append(outer)
        if ramp && !sung && !reduce { speedRamp(g, outer, inner, i, size: size, p: p, tilt: tilt, col: col) }
        return outer
    }

    /// The line set as one huge block that fills its zone, filling in as it is sung. `rise`: words climb out from behind their
    /// own bottom edge instead; `stretch`: rows centred, each word swells a little as it is sung.
    private func buildBillboard(_ g: CALayer, rise: Bool = false, stretch: Bool = false, ramp: Bool = false, prism: Bool = false) {
        let n = words.joined(separator: " ").utf16.count
        let f = flowFit(u * (n <= 12 ? 0.23 : n <= 26 ? 0.185 : n <= 44 ? 0.155 : 0.13), maxW: area.width * 0.86, maxH: u * 0.74, lineK: 1.12, gapK: 0.2)
        let spots = flowSpots(f, centerX: stretch ? area.width / 2 : nil, centerY: area.height * 0.56)
        let key = keyWord()
        let last = max(words.count - 1, 1)
        for i in words.indices {  // prism: the colour runs across the line, from the song's first tone to its second
            sungWord(g, i, size: f.size, at: spots[i], key: !prism && i == key, mark: prism ? i == key : nil, dim: rise || ramp ? 0 : 0.26,
                     reveal: rise, bump: stretch, ramp: ramp, tint: prism ? paletteAt(CGFloat(i) / CGFloat(last)) : nil)
        }
        if !rise && !stretch && !ramp && !prism {
            g.transform = CATransform3DMakeRotation(-0.04, 0, 0, 1)
            slide(g, "position.y", from: -u * 0.03, at: 0, dur: 0.35)
        }
    }

    /// Words of different sizes dropped across the screen in reading order, each tilted its own way, the key word biggest.
    private func buildCollage(_ g: CALayer, drop: Bool = false) {
        let n = words.joined(separator: " ").utf16.count
        let key = keyWord()
        var base = u * (n <= 12 ? 0.21 : n <= 26 ? 0.155 : n <= 44 ? 0.12 : 0.095)
        // Keep the same composition if a timing correction rebuilds this phrase.
        func variation(_ i: Int) -> CGFloat { sin(CGFloat(i*13+phraseIndex*7)*1.37) }
        let k = words.indices.map { $0 == key ? CGFloat(1.48) : 1 + 0.13*variation($0) }
        var rows: [[Int]] = [[]], rowW: [CGFloat] = [0], rowH: [CGFloat] = [], widths: [CGFloat] = [], block: CGFloat = 0
        for _ in 0..<6 {
            widths = words.indices.map { measure(words[$0], base * k[$0]) }
            rows = [[]]; rowW = [0]
            let gap = base * 0.24
            for i in words.indices {
                if !rows[rows.count - 1].isEmpty && rowW[rowW.count - 1] + gap + widths[i] > area.width * 0.86 { rows.append([]); rowW.append(0) }
                rowW[rowW.count - 1] += (rows[rows.count - 1].isEmpty ? 0 : gap) + widths[i]
                rows[rows.count - 1].append(i)
            }
            rowH = rows.map { r in r.map { base * 1.16 * k[$0] }.max() ?? base }
            block = rowH.reduce(0, +)
            if block <= u * 0.74 { break }
            base *= 0.84
        }
        var y = area.height * 0.56 + block / 2
        for (r, row) in rows.enumerated() {
            y -= rowH[r] / 2
            var x = (area.width - rowW[r]) / 2 + 0.035*variation(r) * area.width
            x = min(max(x, area.width * 0.04), max(area.width * 0.96 - rowW[r], area.width * 0.04))
            for i in row {
                let p = CGPoint(x: x + widths[i] / 2, y: y + 0.055*variation(i) * rowH[r])
                let w = sungWord(g, i, size: base * k[i], at: p, tilt: 0.045*variation(i+2), key: i == key, dim: drop ? 0 : 0.2, pop: !drop)
                if drop && !done(i) {  // `drop`: hidden until sung, then falls in and bounces
                    appear(w, start(i)); draw(w, from: born + start(i))
                    spring(w, "position.y", from: Double(u * 0.21), to: 0, at: start(i), additive: true, damping: 17, stiffness: 185)
                }
                x += widths[i] + base * 0.24
            }
            y -= rowH[r] / 2
        }
    }

    /// One word at a time, huge, with the whole line small underneath filling in as it goes.
    private func buildSolo(_ g: CALayer) {
        let key = keyWord()
        let sm = flowFit(u * 0.055, maxW: area.width * 0.78, maxH: u * 0.17, lineK: 1.12)
        let spots = flowSpots(sm, centerY: u * 0.27)
        for i in words.indices { sungWord(g, i, size: sm.size, at: spots[i], dim: 0.32) }
        for i in words.indices where !done(i) {
            let size = fit(words[i], u * 0.4, maxW: area.width * 0.84)
            let w = sungWord(g, i, size: size, at: CGPoint(x: area.width / 2, y: u * 0.6), tilt: i % 2 == 0 ? -0.04 : 0.04,
                             key: i == key, mark: true, dim: 0.35, pop: true, markTone: i % 2 == 0 ? accent : accent2)
            window(w, start(i), end(i))
            draw(w, from: born + start(i), until: born + end(i))
        }
    }

    /// Keeps the pictures of a word only around the time it is on screen.
    private func draw(_ word: CALayer, from: CFTimeInterval, until: CFTimeInterval? = nil) {
        func texts(_ l: CALayer) -> [LyricText] { ((l as? LyricText).map { [$0] } ?? []) + (l.sublayers ?? []).flatMap(texts) + (l.mask.map(texts) ?? []) }
        let all = texts(word), now = CACurrentMediaTime()
        func at(_ t: CFTimeInterval, _ held: Bool) {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, t - now)) { [weak word] in
                guard let word else { return }
                CATransaction.begin(); CATransaction.setDisableActions(true); texts(word).forEach { $0.held = held }; CATransaction.commit()
            }
        }
        if from - now > 0.3 { all.forEach { $0.held = true }; at(from - 0.25, false) }
        if let until { at(until + 0.1, true) }
    }

    /// A shouted word or two, as big as the screen allows. It moves whatever the calm setting says, that is the point of it, but never with
    /// Reduce Motion, and nothing flashes: 0 slams down, 1 bursts out of rows of itself, 2 lands letter by letter, 3 hits on a slab of colour.
    private func buildHit(_ g: CALayer, _ kind: Int) {
        let text = words.map { $0.uppercased() }, n = CGFloat(words.count), still = reduce || quiet, white = NSColor.white, hot = lighter(accent)
        let stacked = words.count <= 3, f = flowFit(u * 0.3, maxW: area.width * 0.84, maxH: u * 0.7, weight: .black)
        let sizes = text.map { fit($0, stacked ? u * min(0.62, 0.8 / n) : f.size, maxW: area.width * 0.86, weight: .black) }, flow = flowSpots(f, centerX: area.width / 2, centerY: area.height / 2)
        let block = sizes.reduce(0, +) * 0.92
        var top = area.height / 2 + block / 2
        func key(_ l: CALayer, _ path: String, _ v: [CGFloat], _ t: [Double], _ dur: Double, _ at: Double, additive: Bool = false) {
            let a = CAKeyframeAnimation(keyPath: path); a.values = v; a.keyTimes = t.map { NSNumber(value: $0) }; a.duration = dur; a.beginTime = born + at; a.fillMode = .backwards; a.isAdditive = additive
            a.timingFunctions = v.indices.dropFirst().map { CAMediaTimingFunction(name: $0 == 1 ? .easeIn : .easeOut) }
            l.add(a, forKey: path + "|hit\(at)")
        }
        for i in words.indices where !done(i) {
            let size = sizes[i], at = start(i), land = at + 0.13
            let spot = stacked ? CGPoint(x: area.width / 2, y: top - size * 0.46) : flow[i]
            top -= size * 0.92
            let w = measure(text[i], size, weight: .black), last = i == words.count - 1
            let box = CALayer()
            box.bounds = CGRect(x: 0, y: 0, width: w, height: size); box.position = spot
            box.shadowColor = NSColor.black.cgColor; box.shadowOpacity = 0.7; box.shadowRadius = size * 0.05; box.shadowOffset = CGSize(width: 0, height: -size * 0.02)
            g.addSublayer(box)
            let mid = CGPoint(x: w / 2, y: size / 2)
            func copy(_ color: NSColor, outline: NSColor? = nil) -> LyricText {
                let t = txt(text[i], size, color, weight: .black, outline: outline, outlineWidth: 1.6); t.l.position = mid
                return t.l
            }
            if kind == 3 {
                let slab = CALayer()
                slab.name = "ornament"; slab.backgroundColor = accent.blended(withFraction: 0.25, of: .black)?.cgColor
                slab.bounds = CGRect(x: 0, y: 0, width: w + size * 0.34, height: size * 0.94); slab.position = mid; slab.transform = CATransform3DMakeRotation(-0.03, 0, 0, 1)
                box.addSublayer(slab)
                if !still { key(slab, "transform.scale.x", [0, 1.12, 1], [0, 0.6, 1], 0.22, at); key(slab, "position.x", [-area.width * 0.3, 0], [0, 1], 0.13, at, additive: true) }
            }
            let word = CALayer(); word.frame = box.bounds; box.addSublayer(word)
            if kind == 2, !still, text[i].count > 1 {
                for (k, c) in text[i].enumerated() {  // every letter where it stands in the whole word
                    let before = measure(String(text[i].prefix(k)), size, weight: .black) - 2, own = measure(String(c), size, weight: .black)
                    let t = txt(String(c), size, last ? hot : white, weight: .black)
                    t.l.position = CGPoint(x: before + own / 2, y: size / 2); word.addSublayer(t.l)
                    let when = at + Double(k) * min(0.055, 0.3 / Double(text[i].count))
                    key(t.l, "transform.scale", [2.6, 0.94, 1.03, 1], [0, 0.45, 0.7, 1], 0.24, when); key(t.l, "opacity", [0, 1], [0, 1], 0.05, when)
                    key(t.l, "transform.rotation.z", [k % 2 == 0 ? 0.35 : -0.35, 0], [0, 1], 0.11, when, additive: true)
                }
            } else { word.addSublayer(copy(kind == 3 || !last ? white : hot)) }
            guard !still else {
                if !quiet { appear(box, at) }
                continue
            }
            if kind == 1 {  // the word again above and below, in outline, shooting in from both sides
                for r in [-2, -1, 1, 2] {
                    let o = copy(.clear, outline: hot.withAlphaComponent(abs(r) == 1 ? 0.75 : 0.4)); o.name = "bleed"; o.position.y += CGFloat(r) * size * 0.86; o.zPosition = -1
                    box.insertSublayer(o, at: 0); appear(o, at)
                    key(o, "position.x", [(r % 2 == 0 ? 1 : -1) * area.width * 0.9, 0], [0, 1], 0.2, at, additive: true)
                    key(o, "opacity", [1, 1, 0], [0, 0.45, 1], 1.1, at); o.opacity = 0
                }
            } else {  // on landing, two outlines of the word are knocked out of it
                for (k, far) in [1.45, 1.95].enumerated() {
                    let o = copy(.clear, outline: hot); o.name = "bleed"; o.opacity = 0
                    box.insertSublayer(o, at: 0)
                    key(o, "transform.scale", [1, 1, CGFloat(far)], [0, 0.01, 1], 0.55, land + Double(k) * 0.05); key(o, "opacity", [0, 0.8, 0], [0, 0.04, 1], 0.55, land + Double(k) * 0.05)
                }
            }
            if kind != 2 {
                key(word, "transform.scale", [kind == 0 ? 3 : 1.8, 0.92, 1.05, 1], [0, 0.32, 0.6, 1], 0.4, at); key(word, "opacity", [0, 1], [0, 1], 0.06, at)
            }
            key(g, "position.y", [0, -u * 0.02, u * 0.011, -u * 0.005, 0], [0, 0.15, 0.45, 0.75, 1], 0.28, land, additive: true)  // the screen takes the blow, once
            key(box, "transform.scale", [1, 1.06], [0, 1], min(max(d[i + 1] - d[i], 0.6), 3), land + 0.27)  // held notes keep pressing closer
        }
    }

    /// The whole line on one wide curve across the screen, every word turned to follow it.
    private func buildArc(_ g: CALayer) {
        let key = keyWord()
        var size = u * 0.18
        var widths: [CGFloat] = [], total: CGFloat = 0
        for _ in 0..<12 {
            widths = words.map { measure($0, size) }
            total = widths.reduce(0, +) + size * 0.26 * CGFloat(max(words.count - 1, 0))
            if total <= area.width * 0.84 { break }
            size *= 0.88
        }
        let r = area.width * 0.72, frown = Bool.random(), cx = area.width / 2
        let cy = frown ? area.height * 0.62 - r : area.height * 0.40 + r
        var s = -total / 2
        for i in words.indices {
            let phi = (s + widths[i] / 2) / r
            let p = CGPoint(x: cx + r * sin(phi), y: cy + (frown ? r * cos(phi) : -r * cos(phi)))
            sungWord(g, i, size: size, at: p, tilt: frown ? -phi : phi, key: i == key, dim: 0.28)
            s += widths[i] + size * 0.26
        }
    }

    /// Time warp: the block punches in from big at full speed, brakes into slow motion and creeps closer for the rest of the
    /// line (the animations run on a wrapper layer, so the zone and tilt transforms are not disturbed).
    private func buildWarp(_ g: CALayer) {
        let box = CALayer(); box.frame = CGRect(origin: .zero, size: area.size); g.addSublayer(box)
        let inner = CALayer(); inner.frame = box.bounds; box.addSublayer(inner)
        buildBillboard(inner)
        guard !quiet, !reduce else { return }
        let punch = CABasicAnimation(keyPath: "transform.scale"); punch.fromValue = 1.9; punch.toValue = 1
        punch.duration = 0.6 / rate; punch.timingFunction = CAMediaTimingFunction(controlPoints: 0.03, 0.95, 0.1, 1)
        punch.beginTime = born; punch.fillMode = .backwards
        box.add(punch, forKey: "punch")
        let fadeIn = CABasicAnimation(keyPath: "opacity"); fadeIn.fromValue = 0; fadeIn.toValue = 1; fadeIn.duration = 0.12; fadeIn.beginTime = born; fadeIn.fillMode = .backwards
        box.add(fadeIn, forKey: "fadeIn")
        let creep = CABasicAnimation(keyPath: "transform.scale"); creep.fromValue = 1; creep.toValue = 1.08
        creep.duration = max(0.8, d[words.count] - 0.6); creep.beginTime = born + 0.6 / rate
        creep.fillMode = .both; creep.isRemovedOnCompletion = false
        box.add(creep, forKey: "creep")
    }

    // MARK: colour from the song

    private func lighter(_ c: NSColor) -> NSColor { c.blended(withFraction: 0.3, of: .white) ?? c }
    /// A colour `t` (0...1) of the way from the song's first tone to its second, lightened so it stays soft on a dark backdrop.
    private func paletteAt(_ t: CGFloat) -> NSColor { lighter(accent).blended(withFraction: t, of: lighter(accent2)) ?? lighter(accent) }
    private func isEcho(_ i: Int) -> Bool { i == words.count - 1 && words.count > 2 && words[i].filter { $0.isLetter }.count >= 3 && i != keyWord() }

    /// A second tone for the line: a palette colour that is not the accent, else the accent's hue turned part way round.
    private func otherTone() -> NSColor {
        func dist(_ a: NSColor, _ b: NSColor) -> CGFloat {
            guard let x = a.usingColorSpace(.sRGB), let y = b.usingColorSpace(.sRGB) else { return 1 }
            return abs(x.redComponent - y.redComponent) + abs(x.greenComponent - y.greenComponent) + abs(x.blueComponent - y.blueComponent)
        }
        if let c = palette.first(where: { dist($0, accent) > 0.5 }) { return c }
        let a = accent.usingColorSpace(.sRGB) ?? accent
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
        a.getHue(&h, saturation: &sat, brightness: &b, alpha: &al)
        return NSColor(hue: (h + 0.4).truncatingRemainder(dividingBy: 1), saturation: max(sat, 0.5), brightness: max(b, 0.85), alpha: 1)
    }

    /// A backdrop painted from the song: the album cover (or, without one, soft blobs of the palette) shrunk to a few pixels and
    /// stretched back up with smoothing, darkened, with a vignette. `alpha` is how much of the wallpaper it hides.
    private func mesh(alpha: Float, dark: CGFloat) -> CALayer {
        let w = 16, h = 10
        let l = CALayer()
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return l }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.interpolationQuality = .high
        if let cover {
            ctx.draw(cover, in: rect)
        } else {
            ctx.setFillColor((accent.blended(withFraction: 0.6, of: .black) ?? .black).cgColor); ctx.fill(rect)
            let spots: [(CGFloat, CGFloat)] = [(0.2, 0.7), (0.85, 0.3), (0.55, 0.05)]
            for (k, c) in ((palette.isEmpty ? [accent, accent2] : palette) + [accent]).prefix(3).enumerated() {
                guard let grad = CGGradient(colorsSpace: cs, colors: [c.cgColor, c.withAlphaComponent(0).cgColor] as CFArray, locations: nil) else { continue }
                let p = CGPoint(x: spots[k].0 * CGFloat(w), y: spots[k].1 * CGFloat(h))
                ctx.drawRadialGradient(grad, startCenter: p, startRadius: 0, endCenter: p, endRadius: CGFloat(w) * 0.7, options: [])
            }
        }
        ctx.setFillColor(NSColor.black.withAlphaComponent(dark).cgColor); ctx.fill(rect)
        if let vg = CGGradient(colorsSpace: cs, colors: [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.5).cgColor] as CFArray, locations: nil) {
            let c = CGPoint(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
            ctx.drawRadialGradient(vg, startCenter: c, startRadius: CGFloat(h) * 0.2, endCenter: c, endRadius: CGFloat(w) * 0.62, options: [.drawsAfterEndLocation])
        }
        ctx.setFillColor(NSColor(white: 0.12, alpha: 0.28).cgColor); ctx.fill(rect)  // takes the edge off loud covers
        // stretch it up in two steps with smoothing, so no blocks show
        if let small = ctx.makeImage(), let big = CGContext(data: nil, width: 192, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            big.interpolationQuality = .high
            big.draw(small, in: CGRect(x: 0, y: 0, width: 192, height: 120))
            l.contents = big.makeImage()
        } else { l.contents = ctx.makeImage() }
        l.contentsGravity = .resize; l.magnificationFilter = .linear; l.opacity = alpha
        return l
    }

    // MARK: Album scenes

    /// The large art is retained across lines. Only a few paths drift on the compositor.
    private var illustration: AlbumIllustrations {
        AlbumIllustrations(color: accent, second: accent2, scale: scale, still: reduce)
    }

    private func albumArt(_ look: Look, size: CGSize) -> CALayer {
        let w = size.width, h = size.height
        let art = mesh(alpha: 1, dark: 0.62)
        art.bounds = CGRect(origin: .zero, size: size)
        art.masksToBounds = true
        let pearl = accent.blended(withFraction: 0.58, of: .white) ?? .white
        func drift(_ layer: CALayer, _ dx: CGFloat, _ duration: Double) {
            guard !reduce else { return }
            let a = CABasicAnimation(keyPath: "position.x")
            a.isAdditive = true; a.fromValue = 0; a.toValue = dx
            a.duration = duration; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(a, forKey: "drift")
        }
        for (i, color) in [accent, accent2].enumerated() {
            let light = CAGradientLayer()
            light.name = "wash"
            light.frame = CGRect(x: i == 0 ? -0.49*w : 0.25*w, y: i == 0 ? 0.04*h : -0.65*h, width: 1.2*w, height: 1.45*h)
            light.type = .radial; light.startPoint = CGPoint(x: 0.5, y: 0.5); light.endPoint = CGPoint(x: 1, y: 1)
            light.colors = [color.withAlphaComponent(0.44).cgColor, color.withAlphaComponent(0).cgColor]
            art.addSublayer(light)
            drift(light, i == 0 ? 0.12*w : -0.12*w, 12 + Double(i)*4)
        }
        if look == .nocturne {
            let moon = CALayer()
            moon.frame = CGRect(x: 0.72*w, y: 0.69*h, width: h*0.115, height: h*0.115)
            moon.cornerRadius = h*0.0575; moon.backgroundColor = pearl.cgColor
            moon.shadowColor = pearl.cgColor; moon.shadowOpacity = 0.75; moon.shadowRadius = h*0.07
            art.addSublayer(moon)
            for i in 0..<36 {
                let x = CGFloat((i*37+11)%101)/101, y = CGFloat((i*i*7+13)%47)/100 + 0.5
                let r = h * (i%5 == 0 ? 0.002 : 0.001)
                let star = panel(CGRect(x: w*x, y: h*y, width: 2*r, height: 2*r),
                                 pearl.withAlphaComponent(i%5 == 0 ? 0.8 : 0.38), radius: r, in: art)
                if i%5 == 0 { drift(star, w*0.012, 10 + Double(i%8)) }
            }
        }
        if look == .nocturne || look == .tide {
            let hills = look == .nocturne
            for i in 0..<(hills ? 4 : 12) {
                let p = CGMutablePath()
                let y = h * (hills ? 0.29 - CGFloat(i)*0.065 : 0.12 + CGFloat(i)*0.013)
                p.move(to: CGPoint(x: -w*0.2, y: y))
                for j in 1...100 {
                    let t = CGFloat(j)/100
                    let a = (t*9 + CGFloat(i)*1.6)
                    let dy = sin(a)*0.048 + sin(a*2.3)*0.021 + (hills ? sin(a*7)*0.007 + sin(a*19)*0.003 : 0)
                    p.addLine(to: CGPoint(x: (t*1.4-0.2)*w, y: y + h*dy))
                }
                let path = CAShapeLayer()
                path.frame = art.bounds; path.contentsScale = scale
                if hills {
                    p.addLine(to: CGPoint(x: w*1.2, y: -h*0.15)); p.addLine(to: CGPoint(x: -w*0.2, y: -h*0.15)); p.closeSubpath()
                    path.fillColor = (accent2.blended(withFraction: 0.62 + CGFloat(i)*0.105, of: .black) ?? .black).cgColor
                    path.opacity = 0.88; path.name = "wash"
                } else {
                    path.fillColor = nil; path.lineWidth = max(0.65, h*0.001)
                    path.strokeColor = pearl.withAlphaComponent(0.11 + CGFloat(i%4)*0.045).cgColor
                }
                path.path = p; art.addSublayer(path)
                drift(path, w * (i%2 == 0 ? 0.045 : -0.045), 10 + Double(i))
            }
        }
        illustration.scenery(look, on: art)
        if look == .equalizer {
            spectrumBars = (art.sublayers ?? []).compactMap { $0.name == "spectrumBar" ? $0 as? CAShapeLayer : nil }
        }
        return art
    }

    /// Words painted on the wall of the vinyl room: dark on the sunlit plaster, warm and glowing by lamplight.
    private func buildWallLine(_ g: CALayer, _ tokens: [(text: String, space: Bool, at: Int)]) {
        let room = VinylRoom.shared, wall = RoomArt.wall(area.size, mode == .card ? .wide : room.framing), night = room.night
        let f = flowFit(min(wall.height * 0.27, wall.width * 0.115), maxW: wall.width, maxH: wall.height * 0.8, weight: .semibold, lineK: 1.16, serif: true, gapK: 0.24, spaces: tokens.map { $0.space })
        let spots: [(CGFloat, CGFloat)] = [(0, 0.62), (1, 0.5), (0, 0.3), (0.5, 0.75)], at = reduce ? (0.5, 0.5) : spots[phraseIndex % spots.count]
        let wide = f.rowW.max() ?? 0, x0 = wall.minX + (wall.width - wide) * at.0, y = wall.minY + f.block / 2 + max(0, wall.height - f.block) * at.1
        let key = keyWord(), plain = night ? NSColor(srgbRed: 1, green: 0.88, blue: 0.72, alpha: 1) : NSColor(srgbRed: 0.23, green: 0.15, blue: 0.10, alpha: 1)
        let song = accent.usingColorSpace(.sRGB) ?? accent, strong = palette.isEmpty ? plain : (night ? song.blended(withFraction: 0.55, of: plain) : song.blended(withFraction: 0.62, of: plain)) ?? plain
        for (r, row) in f.rows.enumerated() {
            var left = x0 + (wide - f.rowW[r]) * at.0
            for i in row {
                if i != row.first && tokens[i].space { left += f.gap }
                let word = CALayer(); word.position = CGPoint(x: left + f.widths[i] / 2, y: y + f.block / 2 - (CGFloat(r) + 0.5) * f.lineH)
                left += f.widths[i]
                for lit in [false, true] {
                    let t = txt(words[i], f.size, (i == key ? strong : plain).withAlphaComponent(lit ? 0.94 : night ? 0.3 : 0.27), weight: .semibold, serif: true)
                    t.l.position = .zero
                    if night { t.l.shadowColor = NSColor(srgbRed: 1, green: 0.55, blue: 0.2, alpha: 1).cgColor; t.l.shadowOpacity = lit ? 0.75 : 0; t.l.shadowRadius = f.size * 0.16; t.l.shadowOffset = .zero } else { t.l.shadowOpacity = 0 }
                    word.addSublayer(t.l)
                    if lit && !done(i) { if LyricStage.sweep && !reduce { wipe(t.l, at: start(i), dur: spoken(i, chars: words[i].count)) } else { appear(t.l, start(i)) } }
                }
                g.addSublayer(word)
            }
        }
    }

    /// Vary the point of focus across phrases. Keep the same anchor on a clock correction.
    private var phraseIndex = 0
    private func buildAlbumLine(_ g: CALayer, _ look: Look, _ tokens: [(text: String, space: Bool, at: Int)]) {
        let w = area.width, bare = mode == .wallpaper
        let serif = [.nocturne, .sakura, .eclipse].contains(look)
        let weight: NSFont.Weight = serif ? .medium : [.cadence, .equalizer].contains(look) ? .heavy : .semibold
        let unit = min(u, w*0.78)
        let size = unit * (look == .cadence ? 0.148 : 0.111)
        let f = flowFit(size, maxW: w * 0.71, maxH: u * 0.43,
                        weight: weight, lineK: 1.24, serif: serif, gapK: 0.23, spaces: tokens.map { $0.space })
        let offset = look == .eclipse
        let anchors: [CGFloat] = offset ? [0.35, 0.40, 0.33, 0.43] : [0.33, 0.67, 0.40, 0.62]
        let x = reduce ? w*(offset ? 0.38 : 0.5) : w * anchors[phraseIndex]
        let y = reduce ? u*0.56 : u * [0.74, 0.42, 0.36, 0.68][phraseIndex % 4]
        let key = keyWord() ?? words.count / 2
        let pearl = accent.blended(withFraction: 0.52, of: .white) ?? .white
        let kinetic = [.cadence, .metro, .equalizer].contains(look) && rate >= 1
        for (r, row) in f.rows.enumerated() {
            let width = f.rowW[r]
            var left = x - width/2
            for i in row {
                if i != row.first && tokens[i].space { left += f.gap }
                let phase = CGFloat(i) / CGFloat(max(words.count-1, 1))
                let wave: CGFloat
                switch look {
                case .tide: wave = sin(phase * 2 * .pi) * f.size * 0.10
                case .eclipse: wave = sin(phase * .pi) * f.size * 0.14
                default: wave = 0
                }
                let point = CGPoint(x: left + f.widths[i]/2, y: y + f.block/2 - (CGFloat(r)+0.5)*f.lineH + wave)
                left += f.widths[i]
                let word = CALayer()
                word.position = point
                let bright = i == key ? pearl : NSColor.white
                for lit in [false, true] {
                    let t = txt(words[i], f.size, lit ? bright : bright.withAlphaComponent(bare ? 0.65 : 0.45), weight: weight, serif: serif)
                    t.l.position = .zero
                    t.l.shadowColor = NSColor.black.cgColor; t.l.shadowOpacity = bare ? 0.86 : 0.45
                    t.l.shadowRadius = f.size * 0.065; t.l.shadowOffset = CGSize(width: 0, height: -1)
                    word.addSublayer(t.l)
                    if lit && !done(i) {
                        if LyricStage.sweep && !reduce { wipe(t.l, at: start(i), dur: spoken(i, chars: words[i].count)) }
                        else { appear(t.l, start(i)) }
                    }
                }
                g.addSublayer(word)
                guard !quiet && !reduce else { continue }
                let delay = Double(phase)*0.14
                if look == .sakura || look == .fireflies {
                    let a = CAKeyframeAnimation(keyPath: "position")
                    let dy = f.size * (look == .sakura ? 0.32 : -0.26)
                    a.values = [NSValue(point: CGPoint(x: -dy*0.47, y: dy)), NSValue(point: CGPoint(x: dy*0.11, y: dy*0.32)), NSValue(point: .zero)]
                    a.isAdditive = true; a.calculationMode = .cubic; a.fillMode = .backwards
                    a.beginTime = born + delay; a.duration = 0.53 / rate
                    word.add(a, forKey: "float")
                } else if look == .hush || look == .eclipse {
                    let a = CABasicAnimation(keyPath: "transform.scale")
                    a.fromValue = 0.955; a.toValue = 1; a.duration = 0.55
                    a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    word.add(a, forKey: "settle")
                } else {
                    slide(word, kinetic ? "position.x" : "position.y", from: kinetic ? (r%2 == 0 ? -1 : 1)*f.size*0.68 : -f.size*0.38,
                          at: delay, dur: kinetic ? 0.26 : 0.52)
                }
                if !done(i) && [.metro, .equalizer].contains(look) {
                    let a = CAKeyframeAnimation(keyPath: look == .metro ? "position.x" : "transform.scale")
                    a.isAdditive = look == .metro
                    if look == .metro { a.values = [-f.size*0.10, 0, 0] }
                    else { a.values = [1, 1.09, 1] }
                    a.keyTimes = [0, 0.35, 1]; a.duration = min(0.65, max(0.2, end(i)-start(i)))
                    a.beginTime = born + start(i); a.calculationMode = .cubic
                    word.add(a, forKey: "accent")
                }
                if !done(i) && (look == .cadence || look == .tide) {
                    let lift = CAKeyframeAnimation(keyPath: "position.y")
                    lift.isAdditive = true; lift.values = [0, f.size*(kinetic ? 0.15 : 0.06), 0]
                    lift.keyTimes = [0, 0.36, 1]; lift.calculationMode = .cubic
                    lift.beginTime = born + start(i); lift.duration = min(0.75, max(0.28, end(i)-start(i)))
                    word.add(lift, forKey: "lift")
                }
            }
        }
        // A small drawn motif stays with the phrase even on a transparent desktop.
        let path = CGMutablePath()
        let radius = f.size * 0.14
        let top = y + f.block/2 + radius*1.9
        if ![.hush, .nocturne, .tide, .cadence].contains(look) {
            illustration.ornament(look, in: g, center: CGPoint(x: x, y: top), radius: radius*1.32,
                                  starts: words.indices.map(start), born: born)
            return
        }
        for j in 0..<8 {
            let theta = CGFloat(j) * .pi / 4
            let length = j%2 == 0 ? radius : radius*0.27
            let p = CGPoint(x: x + cos(theta)*length, y: top + sin(theta)*length)
            if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        if look == .tide || look == .cadence {
            for side: CGFloat in [-1, 1] {
                let flourish = CGMutablePath()
                flourish.move(to: CGPoint(x: x + side*radius*2, y: top))
                let reach = min(f.size*1.25, w*0.14)
                flourish.addCurve(to: CGPoint(x: x + side*reach, y: top),
                                  control1: CGPoint(x: x + side*reach*0.55, y: top + radius*0.65),
                                  control2: CGPoint(x: x + side*reach*0.75, y: top - radius*0.65))
                let stroke = CAShapeLayer()
                stroke.frame = g.bounds; stroke.path = flourish; stroke.fillColor = nil
                stroke.strokeColor = pearl.withAlphaComponent(0.72).cgColor
                stroke.lineWidth = max(1, f.size*0.015); stroke.lineCap = .round; stroke.contentsScale = scale
                g.addSublayer(stroke)
                if !reduce && !quiet {
                    let a = CABasicAnimation(keyPath: "strokeEnd")
                    a.fromValue = 0; a.toValue = 1; a.duration = 0.6 / rate
                    a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    stroke.add(a, forKey: "draw")
                }
            }
        }
        let glint = CAShapeLayer()
        glint.frame = g.bounds; glint.path = path; glint.fillColor = pearl.cgColor; glint.contentsScale = scale
        g.addSublayer(glint)
        if !quiet { slide(glint, "position.y", from: -radius*2, at: 0, dur: 0.64) }
    }

    // MARK: marked page and highlight edit

    /// A page of the song: earlier lines above in a dim serif, the line being sung lit with a marker pen sweeping behind each word
    /// in the song's colour, the next line below. Every new line scrolls the page up by one line.
    private func buildMarker(_ g: CALayer, _ history: [String], _ next: String) {
        let past = Array(history.suffix(5))
        let cur = words.joined(separator: " ")
        let colW = area.width * 0.7
        let size0 = u * 0.058
        var size = size0
        for line in past + [cur, next] where !line.isEmpty {
            let w = measure(line, size0, weight: .medium, serif: true)
            if w > colW { size = min(size, size0 * colW / w) }
        }
        let pitch = size * 1.62, x0 = (area.width - colW) / 2, yCur = area.height * 0.52
        func markRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ color: NSColor, grow s: Double?, dur: Double = 0.2) {
            let m = CALayer()
            m.anchorPoint = CGPoint(x: 0, y: 0.5)
            m.bounds = CGRect(x: 0, y: 0, width: w, height: size * 0.92)
            m.position = CGPoint(x: x, y: y - size * 0.04)
            m.backgroundColor = color.cgColor; m.cornerRadius = size * 0.16
            g.addSublayer(m)
            if let s { self.grow(m, at: s, dur: dur) }
        }
        for (k, line) in past.reversed().enumerated() {  // nearest line first
            let y = yCur + pitch * CGFloat(k + 1)
            if let key = line.split(separator: " ").max(by: { $0.count < $1.count }), key.filter({ $0.isLetter }).count >= 4, let r = line.range(of: String(key)) {
                let prefix = String(line[line.startIndex..<r.lowerBound])
                let px = prefix.isEmpty ? 0 : measure(prefix, size, weight: .medium, serif: true) - 2
                markRect(x0 + px - size * 0.08, y, measure(String(key), size, weight: .medium, serif: true) - 2 + size * 0.16, accent.withAlphaComponent(0.3), grow: nil)
            }
            let t = txt(line, size, NSColor.white.withAlphaComponent(max(0.12, 0.34 - 0.05 * CGFloat(k))), weight: .medium, serif: true)
            place(t, x0 + t.w / 2, y, in: g)
        }
        let key = keyWord(), echoI = words.indices.first(where: { isEcho($0) })
        var x = x0
        for i in words.indices {
            let cjk = words[i].utf16.first.map { isCJKUnit($0) } ?? false
            let base = txt(words[i], size, NSColor.white.withAlphaComponent(0.36), weight: .medium, serif: true)
            let lit = txt(words[i], size, .white, weight: .medium, serif: true)
            let hue = i == key ? accent : (i == echoI ? accent2 : accent)
            markRect(x - size * 0.08, yCur, base.w + size * 0.16 - 2, hue.withAlphaComponent(i == key ? 0.62 : 0.42),
                     grow: done(i) ? nil : start(i), dur: spoken(i, chars: words[i].count))
            place(base, x + base.w / 2, yCur, in: g); place(lit, x + base.w / 2, yCur, in: g)
            if !done(i) { wipe(lit.l, at: start(i), dur: spoken(i, chars: words[i].count)) }
            x += base.w + (cjk ? 0 : size * 0.28)
        }
        if !next.isEmpty {
            let t = txt(next, size, NSColor.white.withAlphaComponent(0.22), weight: .medium, serif: true)
            place(t, x0 + t.w / 2, yCur - pitch, in: g)
        }
        if !quiet && !reduce {  // the page scrolls up one line
            let a = CABasicAnimation(keyPath: "position.y"); a.isAdditive = true; a.fromValue = -pitch; a.toValue = 0; a.duration = 0.5
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1); a.beginTime = born; a.fillMode = .backwards
            g.add(a, forKey: "scroll")
        }
    }

    /// A highlight edit: the line is cut into short chunks and each chunk takes the screen on its own, in a new zone and with its
    /// own way of arriving (whip, drop, zoom, swing), gone as the next one lands.
    private func buildCuts(_ g: CALayer) {
        var chunks: [[Int]] = [[]]
        var chars = 0
        for i in words.indices {
            if !chunks[chunks.count - 1].isEmpty && (chunks[chunks.count - 1].count >= 3 || chars + words[i].count > 14) { chunks.append([]); chars = 0 }
            chunks[chunks.count - 1].append(i); chars += words[i].count + 1
        }
        let key = keyWord()
        var lastZone = Int.random(in: 0..<Self.zones.count)
        for (j, ch) in chunks.enumerated() where !ch.allSatisfy({ done($0) }) {
            var z = lastZone
            while z == lastZone { z = Int.random(in: 0..<Self.zones.count) }
            lastZone = z
            let zn = Self.zones[z]
            let s = start(ch[0]), e = end(ch[ch.count - 1])
            let size = fit(ch.map { words[$0] }.joined(separator: " "), u * 0.24, maxW: (zn.s >= 1 ? 0.8 : 0.5) * area.width)
            let widths = ch.map { measure(words[$0], size) }
            let gap = size * 0.24
            var x = zn.x * area.width - (widths.reduce(0, +) + gap * CGFloat(ch.count - 1)) / 2
            let kind = j % 4
            for (n, i) in ch.enumerated() {
                let w = sungWord(g, i, size: size, at: CGPoint(x: x + widths[n] / 2, y: zn.y * area.height), tilt: [-0.05, 0.04, -0.03, 0.05][kind],
                                 key: i == key, mark: i == key, dim: 0.3, pop: kind == 2)
                window(w, s, e)
                x += widths[n] + gap
                guard !quiet, !reduce else { continue }
                switch kind {
                case 0:
                    let a = CABasicAnimation(keyPath: "position.x"); a.isAdditive = true; a.fromValue = (j % 8 < 4 ? -1 : 1) * area.width * 0.45; a.toValue = 0
                    a.duration = 0.4; a.timingFunction = CAMediaTimingFunction(controlPoints: 0.04, 0.95, 0.12, 1); a.beginTime = born + s; a.fillMode = .backwards
                    w.add(a, forKey: "whip")
                case 1: spring(w, "position.y", from: Double(u * 0.35), to: 0, at: s, additive: true, damping: 11, stiffness: 190)
                case 3: spring(w, "transform.rotation.z", from: j % 8 < 4 ? 0.5 : -0.5, to: 0, at: s, additive: true, damping: 9, stiffness: 160)
                default: break
                }
            }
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
    win.level = .floating  // stays in front, so a screenshot of the screen shows it
    win.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    LyricStage.lookChoice = look.rawValue
    LyricStage.backdrop = mode
    if ProcessInfo.processInfo.environment["HUSS_TEMPO"] == "hype" { LyricStage.tempo = .hype }
    LyricStage.palette = [.systemPink, .systemYellow, .systemTeal]
    let cctx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    for k in 0..<40 {  // a stand-in album cover: coloured blobs
        cctx.setFillColor(NSColor(hue: CGFloat(k) / 40, saturation: 0.8, brightness: 0.95, alpha: 1).cgColor)
        cctx.fillEllipse(in: CGRect(x: CGFloat.random(in: -50...350), y: CGFloat.random(in: -50...350), width: 140, height: 140))
    }
    LyricStage.cover = cctx.makeImage()
    let lines = (ProcessInfo.processInfo.environment["HUSS_LINES"]?.components(separatedBy: "|")) ?? ["How many opps you really got?", "I'm finna pass on this body, I'm John Stockton", "Ayy, Mustard on the beat, hoe", "Deebo, any rap nigga, he a free throw"]
    if let movie = ProcessInfo.processInfo.environment["HUSS_MOVIE"] {  // video looks: play a real file and photograph the real window
        let library = VideoLibrary.shared, song = VideoSong(artist: "Driftlight", title: "Demo \(getpid())")
        library.online = false
        library.select(song)
        library.link(URL(fileURLWithPath: movie), to: song)
        LyricStage.calm = ProcessInfo.processInfo.environment["HUSS_LIVELY"] == nil
        let began = CACurrentMediaTime()
        let clock = Timer(timeInterval: 0.5, repeats: true) { _ in stage.scene.syncVideo(CACurrentMediaTime() - began + 1, offset: 0) }
        RunLoop.main.add(clock, forMode: .common)
        func shoot(_ name: String) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l\(win.windowNumber)", out.appendingPathComponent(name + ".png").path]
            try? p.run()
        }
        for (n, line) in ["falling asleep under the lights", "RUDE!", "星が降る夜", "I don't know why you left me here alone tonight"].enumerated() {
            let count = lyricTokens(line).count
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(n) * 3) {
                stage.show(line, "", (0...count).map { Double($0) * 0.3 }, n == 2 ? "Hoshi ga furu yoru" : "", n == 2 ? "A night of falling stars" : "")
                stage.scene.syncVideo(CACurrentMediaTime() - began + 1, offset: 0)
            }
            for off in [0.3, 0.9, 2.2] { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(n) * 3 + off) { shoot("\(look.rawValue)-\(n)-\(off)") } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 13) { library.link(nil, to: song); exit(0) }
        app.run()
    }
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
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { snap("ref") }  // the bare wallpaper, to compare against
    var t = 0.5
    var bornT: CFTimeInterval = 0
    let onlyLine = ProcessInfo.processInfo.environment["HUSS_LINE"].flatMap { Int($0) }  // show just this line (no earlier line in the way)
    for (n, line) in lines.enumerated() where onlyLine == nil || n == onlyLine {
        let toks = lyricTokens(line).count
        let next = n + 1 < lines.count ? lines[n + 1] : ""
        DispatchQueue.main.asyncAfter(deadline: .now() + t) {
            stage.scene.host.speed = 1; stage.scene.host.timeOffset = 0  // time runs normally while the line is built
            bornT = CACurrentMediaTime()
            let own = ProcessInfo.processInfo.environment["HUSS_LINES"] != nil  // no readings with your own lines, so the next line shows
            stage.show(line, next, (0...toks).map { Double($0) * 0.38 }, own ? "" : "romanization of line \(n + 1)", own ? "" : "English translation of line \(n + 1)")
        }
        // every frame freezes layer time at an exact offset from the line's start, so frames do not depend on how busy this process is
        for (k, off) in [0.04, 0.09, 0.15, 0.25, 0.5, 1.3, 2.4].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.05 + Double(k) * 0.4) {
                stage.scene.host.speed = 0; stage.scene.host.timeOffset = bornT + off
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { snap("\(look.rawValue)-\(mode.rawValue)-l\(n)-\(k)") }
            }
        }
        t += Double(toks) * 0.38 + 1.6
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
