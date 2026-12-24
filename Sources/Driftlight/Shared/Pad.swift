import CoreGraphics
import Foundation

// The control pad: hold a key and the trackpad's edges become sliders and buttons, its middle takes drawn shapes. This file is
// everything that can be decided without a trackpad: the settings, the actions, what a touch means and which shape was drawn.
// Driftlight has the settings pages, Driftlight Tools does the work (Tools/PadEngine.swift). Tools/build.sh copies this file there.

// MARK: - Actions

enum PadGroup: String, CaseIterable { case music = "Music and sound", screen = "Screen", mac = "Your Mac", editing = "Editing", tabs = "Tabs and windows", place = "Window layout", open = "Open something", other = "Anything else", driftlight = "Driftlight" }

enum PadKind: String, CaseIterable, Codable {
    case nothing
    case playPause, next, previous, volumeUp, volumeDown, mute
    case brighter, darker, displaySleep, lock, shotArea, shotScreen, shotTools
    case missionControl, appWindows, showDesktop, spotlight
    case copy, paste, cut, undo, redo, selectAll
    case newTab, closeTab, nextTab, previousTab, back, forward, reload, minimize, fullScreen, lastApp
    case leftHalf, rightHalf, maximize, nextDisplay
    case item, link
    case keys, text, shortcut, script
    case nextLook, lyrics, lyricsEarlier, lyricsLater, karaoke, nextWallpaper, vinyl

    /// An older or newer file may hold a name this version does not know. That button then does nothing instead of losing the file.
    init(from d: Decoder) throws { self = PadKind(rawValue: try d.singleValueContainer().decode(String.self)) ?? .nothing }

    private static let table: [PadKind: (String, String, PadGroup, String?)] = [
        .nothing: ("Nothing", "circle.slash", .other, nil),
        .playPause: ("Play/Pause", "playpause.fill", .music, nil), .next: ("Next track", "forward.fill", .music, nil), .previous: ("Previous track", "backward.fill", .music, nil),
        .volumeUp: ("Volume up", "speaker.wave.3.fill", .music, nil), .volumeDown: ("Volume down", "speaker.wave.1.fill", .music, nil), .mute: ("Mute", "speaker.slash.fill", .music, nil),
        .brighter: ("Brighter", "sun.max.fill", .screen, nil), .darker: ("Darker", "sun.min.fill", .screen, nil), .displaySleep: ("Sleep display", "moon.zzz.fill", .screen, nil), .lock: ("Lock screen", "lock.fill", .screen, nil),
        .shotArea: ("Screenshot an area", "camera.viewfinder", .screen, "cmd+shift+4"), .shotScreen: ("Screenshot the screen", "camera.fill", .screen, "cmd+shift+3"), .shotTools: ("Screenshot tools", "camera.metering.center.weighted", .screen, "cmd+shift+5"),
        .missionControl: ("Mission Control", "rectangle.3.group.fill", .mac, nil), .appWindows: ("App windows", "macwindow.on.rectangle", .mac, nil), .showDesktop: ("Show desktop", "menubar.dock.rectangle", .mac, nil), .spotlight: ("Spotlight", "magnifyingglass", .mac, "cmd+space"),
        .copy: ("Copy", "doc.on.doc.fill", .editing, "cmd+c"), .paste: ("Paste", "doc.on.clipboard.fill", .editing, "cmd+v"), .cut: ("Cut", "scissors", .editing, "cmd+x"), .undo: ("Undo", "arrow.uturn.backward", .editing, "cmd+z"),
        .redo: ("Redo", "arrow.uturn.forward", .editing, "cmd+shift+z"), .selectAll: ("Select all", "selection.pin.in.out", .editing, "cmd+a"),
        .newTab: ("New tab", "plus.square.fill", .tabs, "cmd+t"), .closeTab: ("Close tab", "xmark.square.fill", .tabs, "cmd+w"), .nextTab: ("Next tab", "arrow.right.square.fill", .tabs, "ctrl+tab"), .previousTab: ("Previous tab", "arrow.left.square.fill", .tabs, "ctrl+shift+tab"),
        .back: ("Back", "chevron.backward", .tabs, "cmd+["), .forward: ("Forward", "chevron.forward", .tabs, "cmd+]"), .reload: ("Reload", "arrow.clockwise", .tabs, "cmd+r"), .minimize: ("Minimize", "minus.rectangle.fill", .tabs, "cmd+m"),
        .fullScreen: ("Full screen", "arrow.up.left.and.arrow.down.right", .tabs, "ctrl+cmd+f"), .lastApp: ("Last app", "arrow.left.arrow.right", .tabs, nil),
        .leftHalf: ("Left half", "rectangle.lefthalf.filled", .place, nil), .rightHalf: ("Right half", "rectangle.righthalf.filled", .place, nil), .maximize: ("Fill the screen", "rectangle.fill", .place, nil), .nextDisplay: ("To the next display", "rectangle.on.rectangle", .place, nil),
        .item: ("App, file or folder", "app.fill", .open, nil), .link: ("Link", "link", .open, nil),
        .keys: ("Keyboard shortcut", "command", .other, nil), .text: ("Type text", "character.cursor.ibeam", .other, nil), .shortcut: ("Run a Shortcut", "square.2.layers.3d.fill", .other, nil), .script: ("Run a command", "terminal.fill", .other, nil),
        .nextLook: ("Next lyric look", "wand.and.stars", .driftlight, nil), .lyrics: ("Lyrics on or off", "quote.bubble.fill", .driftlight, nil), .lyricsEarlier: ("Lyrics earlier", "gobackward", .driftlight, nil), .lyricsLater: ("Lyrics later", "goforward", .driftlight, nil),
        .karaoke: ("Karaoke on or off", "music.mic", .driftlight, nil), .nextWallpaper: ("Next wallpaper", "photo.fill", .driftlight, nil), .vinyl: ("Vinyl room on or off", "opticaldisc.fill", .driftlight, nil)
    ]
    var title: String { Self.table[self]!.0 }
    var symbol: String { Self.table[self]!.1 }
    var group: PadGroup { Self.table[self]!.2 }
    var keys: String? { Self.table[self]!.3 }
    /// What has to be filled in, nil when the action is complete by itself.
    var asks: String? {
        switch self {
        case .item: "Choose an app, file or folder"; case .link: "https://"; case .keys: "Press the keys"; case .text: "Text to type"; case .shortcut: "Name of the Shortcut"; case .script: "Command, run by zsh"
        default: nil
        }
    }
}

struct PadAction: Codable, Hashable {
    var kind: PadKind, value = "", name = ""
    init(_ kind: PadKind, _ value: String = "", _ name: String = "") { self.kind = kind; self.value = value; self.name = name }
    enum CodingKeys: CodingKey { case kind, value, name }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        kind = try c.decode(PadKind.self, forKey: .kind); value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""; name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    }
    var title: String {
        if !name.isEmpty { return name }
        switch kind {
        case .item where !value.isEmpty: return URL(fileURLWithPath: value).deletingPathExtension().lastPathComponent
        case .link: return URL(string: value)?.host ?? kind.title
        case .keys: return KeyCombo(value)?.shown ?? kind.title
        case .shortcut where !value.isEmpty: return value
        default: return kind.title
        }
    }
    var symbol: String { kind.symbol }
    /// For the small space of a button.
    var short: String {
        guard name.isEmpty else { return name }
        switch kind { case .shotArea, .shotScreen, .shotTools: return "Screenshot"; case .next: return "Next"; case .previous: return "Previous"; case .lyrics: return "Lyrics"; case .karaoke: return "Karaoke"; case .vinyl: return "Vinyl"; case .maximize: return "Fill"; default: return title }
    }
    var isReady: Bool {
        switch kind {
        case .nothing: false
        case .link: ["http", "https", "mailto", "spotify", "music", "shortcuts", "x-apple.systempreferences"].contains(URL(string: value)?.scheme?.lowercased() ?? "")
        case .keys: KeyCombo(value) != nil
        default: kind.asks == nil || !value.isEmpty
        }
    }
}

/// "cmd+shift+t". Key codes are places on the keyboard.
/// ponytail: US key places, so letters move on AZERTY or Dvorak; look them up with UCKeyTranslate if that is ever needed.
struct KeyCombo: Equatable {
    var code: UInt16, flags: CGEventFlags, text: String
    static let names: [String: UInt16] = {
        var n: [String: UInt16] = ["return": 36, "tab": 48, "space": 49, "delete": 51, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "forwarddelete": 117, "plus": 24,
                                   "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111]
        for (k, c) in zip("asdfhgzxcv", 0...9) { n[String(k)] = UInt16(c) }
        for (k, c) in zip("bqweryt123465=97-80]ou[ip", [11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35]) { n[String(k)] = UInt16(c) }
        for (k, c) in zip("lj'k;\\,/nm.`", [37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 50]) { n[String(k)] = UInt16(c) }
        return n
    }()
    private static let mods: [(String, CGEventFlags, String)] = [("ctrl", .maskControl, "⌃"), ("opt", .maskAlternate, "⌥"), ("shift", .maskShift, "⇧"), ("cmd", .maskCommand, "⌘"), ("fn", .maskSecondaryFn, "fn ")]
    init?(_ s: String) {
        let parts = s.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.last, let c = Self.names[last] else { return nil }
        var f = CGEventFlags()
        for p in parts.dropLast() { guard let m = Self.mods.first(where: { $0.0 == p }) else { return nil }; f.insert(m.1) }
        code = c; flags = f; text = s.lowercased()
    }
    init?(code: UInt16, flags: CGEventFlags) {
        guard let key = Self.names.filter({ $0.value == code }).keys.min(by: { ($0.count, $0) < ($1.count, $1) }) else { return nil }
        let isF = key.count > 1 && key.first == "f"  // F keys always carry the fn flag
        self.init((Self.mods.filter { flags.contains($0.1) && !($0.0 == "fn" && (isF || (115...126).contains(code))) }.map(\.0) + [key]).joined(separator: "+"))
    }
    var shown: String {
        let signs = ["return": "↩", "tab": "⇥", "space": "Space", "delete": "⌫", "esc": "Esc", "left": "←", "right": "→", "up": "↑", "down": "↓", "plus": "+"]
        let key = text.split(separator: "+").last.map(String.init) ?? ""
        return Self.mods.filter { flags.contains($0.1) }.map(\.2).joined() + (signs[key] ?? key.uppercased())
    }
}

// MARK: - Sliders

enum PadSlide: String, CaseIterable, Codable {
    case off, volume, brightness, keyboardLight, scroll, zoom, apps, tabs, desktops, undo, track, own
    init(from d: Decoder) throws { self = PadSlide(rawValue: try d.singleValueContainer().decode(String.self)) ?? .off }
    var title: String {
        switch self {
        case .off: "Off"; case .volume: "Volume"; case .brightness: "Brightness"; case .keyboardLight: "Keyboard brightness"; case .scroll: "Scroll"; case .zoom: "Zoom"; case .apps: "Switch apps"; case .tabs: "Switch tabs"
        case .desktops: "Switch desktops"; case .undo: "Undo and redo"; case .track: "Place in the song or video"; case .own: "Two actions of your own"
        }
    }
    var symbol: String {
        switch self {
        case .off: "circle.slash"; case .volume: "speaker.wave.2.fill"; case .brightness: "sun.max.fill"; case .keyboardLight: "light.max"; case .scroll: "arrow.up.arrow.down"; case .zoom: "plus.magnifyingglass"; case .apps: "square.stack.3d.up.fill"
        case .tabs: "rectangle.stack.fill"; case .desktops: "rectangle.split.3x1.fill"; case .undo: "arrow.uturn.backward"; case .track: "forward.fill"; case .own: "slider.horizontal.3"
        }
    }
    /// How far a finger goes for one step, as a share of the edge. nil: follows the finger without steps.
    var step: Double? {
        switch self {
        case .off, .volume, .brightness, .keyboardLight, .scroll: nil
        case .zoom, .undo, .track: 0.08
        case .apps, .tabs, .own: 0.12
        case .desktops: 0.3
        }
    }
}

struct PadSlider: Codable, Equatable {
    var kind: PadSlide, less = PadAction(.nothing), more = PadAction(.nothing)  // the two actions are only for `own`
    init(_ kind: PadSlide, less: PadAction = PadAction(.nothing), more: PadAction = PadAction(.nothing)) { self.kind = kind; self.less = less; self.more = more }
}

/// Turns a finger's way into whole steps and keeps the rest for later.
struct PadSteps {
    private var rest = 0.0
    mutating func add(_ d: Double, step: Double) -> Int { rest += d; let n = (rest / step).rounded(.towardZero); rest -= n * step; return Int(n) }
}

// MARK: - Layouts

struct PadButton: Codable, Equatable, Identifiable {
    var id = UUID(), action: PadAction, width = 1.0
    init(_ a: PadAction, width: Double = 1) { action = a; self.width = width }
}

struct PadShape: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var action: PadAction
    var on = true
    var samples: [[CGPoint]]  // finger positions, 0 to 1
}

struct PadLayout: Codable, Equatable, Identifiable {
    var app = "", name = "Everything"  // the app's bundle id, "" for every app without its own
    var left = PadSlider(.brightness), right = PadSlider(.volume), bottom = PadSlider(.track)
    var buttons = [PadButton(PadAction(.previous)), PadButton(PadAction(.playPause)), PadButton(PadAction(.next))]
    var shapes: [PadShape] = []
    var top = true, middle = true
    var id: String { app }
    static let most = 8

    /// Files from elsewhere: at most eight buttons, widths that make sense, and nothing that runs, opens or types something on this Mac.
    func safe() -> PadLayout {
        var l = self
        func clean(_ a: PadAction) -> PadAction {
            if [.script, .item, .shortcut, .text].contains(a.kind) { return PadAction(.nothing) }  // typed text can be a command in a terminal
            return a.kind == .link && !["http", "https"].contains(URL(string: a.value)?.scheme?.lowercased() ?? "") ? PadAction(.nothing) : a
        }
        l.buttons = buttons.prefix(Self.most).map { var b = $0; b.action = clean(b.action); b.width = b.width.isFinite ? min(4, max(0.5, b.width)) : 1; return b }
        l.shapes = shapes.prefix(40).map { var s = $0; s.action = clean(s.action); s.samples = s.samples.prefix(12).map { Array($0.prefix(400)) }; return s }
        for p in [\PadLayout.left, \.right, \.bottom] { l[keyPath: p].less = clean(l[keyPath: p].less); l[keyPath: p].more = clean(l[keyPath: p].more) }
        return l
    }
}

enum HoldKey: String, CaseIterable, Codable {
    case leftControl, leftOption, leftCommand, leftShift, fn, rightCommand, rightOption, rightShift, rightControl
    var bit: UInt64 {  // which side is only in these device bits of the flags
        switch self {
        case .leftControl: 0x1; case .leftShift: 0x2; case .rightShift: 0x4; case .leftCommand: 0x8; case .rightCommand: 0x10; case .leftOption: 0x20; case .rightOption: 0x40; case .rightControl: 0x2000; case .fn: 0x80_0000
        }
    }
    var title: String {
        switch self {
        case .leftControl: "Left ⌃"; case .leftOption: "Left ⌥"; case .leftCommand: "Left ⌘"; case .leftShift: "Left ⇧"; case .fn: "fn"
        case .rightCommand: "Right ⌘"; case .rightOption: "Right ⌥"; case .rightShift: "Right ⇧"; case .rightControl: "Right ⌃"
        }
    }
    var code: CGKeyCode {
        switch self {
        case .leftControl: 59; case .leftOption: 58; case .leftCommand: 55; case .leftShift: 56; case .fn: 63; case .rightCommand: 54; case .rightOption: 61; case .rightShift: 60; case .rightControl: 62
        }
    }
    static let all = allCases.reduce(UInt64(0)) { $0 | $1.bit }
    /// Exactly these keys are down, no other modifier.
    static func down(_ keys: Set<HoldKey>, flags: UInt64) -> Bool { !keys.isEmpty && flags & all == keys.reduce(0) { $0 | $1.bit } }
}

enum PadHint: String, CaseIterable, Codable {
    case notch, bottom, pointer, pad, none
    var title: String { switch self { case .notch: "In the notch"; case .bottom: "At the bottom of the screen"; case .pointer: "Beside the pointer"; case .pad: "The whole pad"; case .none: "Nothing" } }
}

struct PadConfig: Codable, Equatable {
    var on = false
    var keys: Set<HoldKey> = [.rightOption]  // right Command is Claude's voice key
    var ticks = true
    var hint = PadHint.notch
    var layouts = [PadLayout(shapes: PadDrawing.starters)]
    var knock = KnockConfig()

    func layout(for app: String?) -> PadLayout { layouts.first { !$0.app.isEmpty && $0.app == app } ?? layouts.first { $0.app.isEmpty } ?? PadLayout() }

    init() {}
    enum CodingKeys: CodingKey { case on, keys, ticks, hint, layouts, knock }
    init(from d: Decoder) throws {  // a missing part keeps its usual value
        let c = try d.container(keyedBy: CodingKeys.self)
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? on
        if let names = try c.decodeIfPresent([String].self, forKey: .keys) { let k = Set(names.compactMap(HoldKey.init)); if !k.isEmpty { keys = k } }
        ticks = try c.decodeIfPresent(Bool.self, forKey: .ticks) ?? ticks
        hint = (try c.decodeIfPresent(String.self, forKey: .hint)).flatMap(PadHint.init) ?? hint
        layouts = try c.decodeIfPresent([PadLayout].self, forKey: .layouts) ?? layouts
        if !layouts.contains(where: { $0.app.isEmpty }) { layouts.insert(PadLayout(shapes: PadDrawing.starters), at: 0) }
        knock = try c.decodeIfPresent(KnockConfig.self, forKey: .knock) ?? knock
    }

    // Actions can run commands, so they are only ever read from this file, which only the user's own account can write.
    // Messages between the halves of the app say "read it again" and never carry an action.
    static let file = SideList.folder.appendingPathComponent("pad.json")
    static func load(_ u: URL = file) -> PadConfig {
        guard let data = try? Data(contentsOf: u) else { return PadConfig() }
        if let c = try? JSONDecoder().decode(PadConfig.self, from: data) { return c }
        let aside = u.deletingLastPathComponent().appendingPathComponent("pad.broken.json")  // kept, never silently overwritten
        try? FileManager.default.removeItem(at: aside); try? FileManager.default.copyItem(at: u, to: aside)
        return PadConfig()
    }
    func save(_ u: URL = PadConfig.file) throws {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try e.encode(self).write(to: u, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }
}

// MARK: - What a touch means

/// One finger while the key is held. Positions are 0 to 1 with y going up. Whatever it returns has to be done, nothing else is.
struct PadTouch {
    enum Zone: String { case left, right, bottom, top, middle }
    enum Out: Equatable {
        case began(Zone), slide(Zone, Double), hover(Int?), press(Int), drawing([CGPoint]), drawn([CGPoint]), tapped, cancelled
    }
    static let topHeight = 0.2, sideWidth = 0.1, bottomHeight = 0.14
    static let slack = 0.012   // a finger that only rests does not move a slider
    static let tap = 0.05      // shorter than this in the middle is a click, not a drawing

    var layout = PadLayout()
    private(set) var zone: Zone?
    private var theirs = false  // two fingers came down: macOS has this touch until every finger is up
    private var from = CGPoint.zero, last = CGPoint.zero, moving = false, over: Int?, line: [CGPoint] = []

    static func zone(at p: CGPoint, in l: PadLayout) -> Zone? {
        if l.top, !l.buttons.isEmpty, p.y > 1 - topHeight { return .top }
        if l.left.kind != .off, p.x < sideWidth { return .left }
        if l.right.kind != .off, p.x > 1 - sideWidth { return .right }
        if l.bottom.kind != .off, p.y < bottomHeight { return .bottom }
        return l.middle && l.shapes.contains { $0.on } ? .middle : nil
    }
    static func button(at x: Double, in l: PadLayout) -> Int? {
        let all = l.buttons.reduce(0) { $0 + $1.width }; var edge = 0.0
        guard all > 0 else { return nil }
        for (i, b) in l.buttons.enumerated() { edge += b.width / all; if x <= edge { return i } }
        return l.buttons.count - 1
    }
    /// Clicks and pointer moves of this touch must not reach other apps. A finger in the middle counts once it really draws.
    var ownsPointer: Bool { zone != nil && (zone != .middle || moving) }

    mutating func frame(_ fingers: [CGPoint], held: Bool) -> [Out] {
        guard held else { defer { reset(); theirs = false }; return zone == nil ? [] : [.cancelled] }
        guard let p = fingers.first else { defer { reset(); theirs = false }; return finish() }
        if fingers.count > 1 { defer { reset(); theirs = true }; return zone == nil ? [] : [.cancelled] }
        if theirs { return [] }
        guard let zone else {
            guard let z = Self.zone(at: p, in: layout) else { theirs = true; return [] }
            self.zone = z; from = p; last = p; line = [p]
            if z == .top { over = Self.button(at: p.x, in: layout); return [.began(z), .hover(over)] }
            return z == .middle ? [] : [.began(z)]
        }
        switch zone {
        case .left, .right, .bottom:
            let along = zone == .bottom ? p.x - last.x : p.y - last.y
            if !moving { guard abs(zone == .bottom ? p.x - from.x : p.y - from.y) > Self.slack else { return [] }; moving = true }
            last = p
            return along == 0 ? [] : [.slide(zone, along / 0.85)]
        case .top:
            let now = p.y > 1 - Self.topHeight - 0.12 ? Self.button(at: p.x, in: layout) : nil  // pulled down and away: changed your mind
            guard now != over else { return [] }
            over = now; return [.hover(now)]
        case .middle:
            guard hypot((p.x - last.x) * PadDrawing.aspect, p.y - last.y) > 0.006 else { return [] }
            line.append(p); last = p
            if !moving { guard hypot((p.x - from.x) * PadDrawing.aspect, p.y - from.y) > Self.tap else { return [] }; moving = true; return [.began(.middle), .drawing(line)] }
            return [.drawing(line)]
        }
    }
    private func finish() -> [Out] {
        switch zone {
        case nil: []
        case .left, .right, .bottom: [.cancelled]  // only takes the hint away
        case .top: over.map { [.press($0)] } ?? [.cancelled]
        case .middle: moving ? [.drawn(line)] : [.tapped]
        }
    }
    private mutating func reset() { zone = nil; moving = false; over = nil; line = [] }
}

// MARK: - Shapes

/// Compares a drawing with the examples: same way round, same start, any size and place. Nothing clear enough means no shape.
enum PadDrawing {
    static let aspect = 1.6  // a trackpad is wider than high
    static let count = 40, limit = 0.135, clear = 0.02  // --test-pad prints how far apart real and strange shapes are
    /// 40 points spread evenly along the line, around its middle, the longer side 1.
    static func even(_ raw: [CGPoint]) -> [CGPoint]? {
        let p = raw.filter { $0.x.isFinite && $0.y.isFinite }.map { CGPoint(x: $0.x * aspect, y: $0.y) }
        guard p.count > 2 else { return nil }
        let total = zip(p, p.dropFirst()).reduce(0.0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        guard total > 0.15 else { return nil }
        var out = [p[0]], i = 1, at = p[0], need = total / Double(count - 1)
        while out.count < count - 1, i < p.count {
            let d = hypot(p[i].x - at.x, p[i].y - at.y)
            if d >= need, d > 0 { at = CGPoint(x: at.x + (p[i].x - at.x) * need / d, y: at.y + (p[i].y - at.y) * need / d); out.append(at); need = total / Double(count - 1) } else { need -= d; at = p[i]; i += 1 }
        }
        while out.count < count { out.append(p[p.count - 1]) }
        let xs = out.map(\.x), ys = out.map(\.y), size = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        guard size > 0.05 else { return nil }
        let mx = (xs.max()! + xs.min()!) / 2, my = (ys.max()! + ys.min()!) / 2
        return out.map { CGPoint(x: ($0.x - mx) / size, y: ($0.y - my) / size) }
    }
    /// 0 is the same line. Where the points are, which way the line goes on average, and which way in the stretch that fits worst:
    /// that last part is what tells a tick from a plain line.
    static func difference(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        var far = 0.0, turns: [Double] = []
        for i in 0..<count { far += hypot(a[i].x - b[i].x, a[i].y - b[i].y) }
        for i in 2..<count {
            let u = CGVector(dx: a[i].x - a[i - 2].x, dy: a[i].y - a[i - 2].y), v = CGVector(dx: b[i].x - b[i - 2].x, dy: b[i].y - b[i - 2].y), l = hypot(u.dx, u.dy) * hypot(v.dx, v.dy)
            turns.append(l > 0 ? 1 - (u.dx * v.dx + u.dy * v.dy) / l : 1)
        }
        let worst = (0...(turns.count - 8)).map { i in turns[i..<i + 8].reduce(0, +) / 8 }.max() ?? 1
        return far / Double(count) * 0.6 + turns.reduce(0, +) / Double(turns.count) * 0.2 + worst * 0.2
    }
    static func difference(_ line: [CGPoint], to s: PadShape) -> Double { s.samples.compactMap(even).map { difference(line, $0) }.min() ?? .infinity }
    static func match(_ raw: [CGPoint], in shapes: [PadShape]) -> PadShape? {
        guard let line = even(raw) else { return nil }
        let r = shapes.filter(\.on).map { ($0, difference(line, to: $0)) }.sorted { $0.1 < $1.1 }
        guard let best = r.first, best.1 < limit, r.count < 2 || r[1].1 - best.1 > clear else { return nil }
        return best.0
    }
    /// A shape already there that a new one could be taken for.
    static func tooClose(_ samples: [[CGPoint]], to shapes: [PadShape]) -> PadShape? {
        let lines = samples.compactMap(even)
        return shapes.first { s in lines.contains { difference($0, to: s) < limit * 0.75 } }
    }

    static func circle(from start: Double, clockwise: Bool, size: Double = 0.3) -> [CGPoint] {
        let way: Double = clockwise ? -1 : 1
        return (0...36).map { (i: Int) -> CGPoint in
            let a: Double = start + Double(i) / 36 * 2 * .pi * way
            return CGPoint(x: 0.5 + cos(a) * size / aspect, y: 0.45 + sin(a) * size)
        }
    }
    static func path(_ corners: [(Double, Double)]) -> [CGPoint] {
        var out: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for i in 0..<12 { let u = Double(i) / 12; out.append(CGPoint(x: a.0 + (b.0 - a.0) * u, y: a.1 + (b.1 - a.1) * u)) }
        }
        if let l = corners.last { out.append(CGPoint(x: l.0, y: l.1)) }
        return out
    }
    private static let circles: [[CGPoint]] = (0..<32).map { circle(from: Double($0 % 16) * .pi / 8, clockwise: $0 < 16) }
    static let starters: [PadShape] = [
        PadShape(name: "Circle", action: PadAction(.missionControl), samples: circles),
        PadShape(name: "Tick", action: PadAction(.shotArea), samples: [path([(0.32, 0.45), (0.43, 0.25), (0.68, 0.7)]), path([(0.35, 0.5), (0.45, 0.25), (0.62, 0.72)]), path([(0.3, 0.4), (0.42, 0.25), (0.72, 0.62)])]),
        PadShape(name: "Z", action: PadAction(.undo), samples: [path([(0.34, 0.7), (0.66, 0.7), (0.34, 0.25), (0.66, 0.25)]), path([(0.38, 0.72), (0.62, 0.7), (0.38, 0.22), (0.62, 0.22)])])
    ]
}
