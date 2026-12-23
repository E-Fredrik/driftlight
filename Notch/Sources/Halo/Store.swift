import AppKit
import IOKit.ps
import Observation
import SwiftUI

/// Everything the notch, glow and widgets draw from. Changed only by events: player notifications, power events, timers.
@MainActor @Observable
final class Store {
    static let shared = Store()
    @ObservationIgnored let defaults = UserDefaults.standard

    var track: Track?
    var art: NSImage?
    var albumColors: [NSColor] = []
    var wallpaperColors: [NSColor] = []
    var battery: Battery?
    var gadgets: [Gadget] = []
    var windowBelow = false  // another app's window sits under the notch
    var notice: Notice?
    var line = ""           // sung now, from Driftlight
    var peek: Track?        // the song that just started
    var timerEnd: Date?
    var timerLabel = ""
    var flash: Strip?       // a short message under the notch
    var jobs: [Job] = []    // terminal commands started with `Halo run`
    var runs: [Run] = []    // Claude Code sessions at work, oldest first
    var asks: [Ask] = []    // questions Claude is waiting on
    @ObservationIgnored var canAsk = false  // the notch is on screen, so a question can be answered there
    var shelf: [URL] = [] { didSet { defaults.set(shelf.map(\.path), forKey: "shelf") } }
    var landed: [URL] = []  // downloads that finished since Halo opened
    var todos: [Todo] = [] { didSet { defaults.set(try? JSONEncoder().encode(todos), forKey: "todos") } }
    var dues: [Due] = []    // to hand in on eLearn, soonest first
    var elearnStatus = "" { didSet { defaults.set(elearnStatus, forKey: "elearnStatus") } }  // Driftlight's settings show it
    var elearnFailed = false
    var away = false        // locked or asleep
    var fullScreen = false  // a full screen app is in front on the MacBook's own screen
    var recorded = false    // some app is recording or sharing the screen
    var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    var weather: Weather?
    var nextEvent: NextEvent?
    var mood: String? { didSet { defaults.set(mood, forKey: "mood") } }

    var vitals: Vitals?     // CPU, GPU, memory and heat; nil until the first look
    var statsOpen = false   // the menu bar numbers were clicked

    var statsOn: Bool { didSet { defaults.set(statsOn, forKey: "stats") } }  // numbers in the menu bar
    var barLayout: BarLayout { didSet { defaults.set(barLayout.text, forKey: "statsLayout") } }
    var barLabels: Bool { didSet { defaults.set(barLabels, forKey: "statsLabels") } }
    var notchOn: Bool { didSet { defaults.set(notchOn, forKey: "notch") } }
    var hideInCaptures: Bool { didSet { defaults.set(hideInCaptures, forKey: "hideInCaptures") } }
    var hapticsOn: Bool { didSet { defaults.set(hapticsOn, forKey: "haptics") } }
    var musicOn: Bool { didSet { defaults.set(musicOn, forKey: "music") } }  // may music widen the closed notch
    var claudeSmall: Bool { didSet { defaults.set(claudeSmall, forKey: "claudeSmall") } }  // Claude at work leaves the closed notch alone; its questions still open it
    var peekOn: Bool { didSet { defaults.set(peekOn, forKey: "peek") } }
    var lyricsOn: Bool { didSet { defaults.set(lyricsOn, forKey: "lyrics") } }
    var glowOn: Bool { didSet { defaults.set(glowOn, forKey: "glow") } }
    var widgetsOn: Bool { didSet { defaults.set(widgetsOn, forKey: "widgets") } }
    var eventsOn: Bool { didSet { defaults.set(eventsOn, forKey: "events") } }
    var downloadsOn: Bool { didSet { defaults.set(downloadsOn, forKey: "downloads") } }
    var elearnOn: Bool { didSet { defaults.set(elearnOn, forKey: "elearn") } }
    var glowStrength: Double { didSet { defaults.set(glowStrength, forKey: "glowStrength") } }
    var city: String { didSet { defaults.set(city, forKey: "city") } }

    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var flashTask: Task<Void, Never>?
    @ObservationIgnored private var peekTask: Task<Void, Never>?
    @ObservationIgnored private var timerTask: Task<Void, Never>?

    init() {
        defaults.register(defaults: ["notch": true, "hideInCaptures": true, "haptics": true, "music": true, "peek": true, "lyrics": true, "glow": true, "widgets": true, "elearn": true, "stats": true, "glowStrength": 0.6])
        notchOn = defaults.bool(forKey: "notch")
        statsOn = defaults.bool(forKey: "stats")
        barLayout = defaults.string(forKey: "statsLayout").map(BarLayout.init) ?? .usual
        barLabels = defaults.bool(forKey: "statsLabels")  // off: only the numbers
        hideInCaptures = defaults.bool(forKey: "hideInCaptures")
        hapticsOn = defaults.bool(forKey: "haptics")
        musicOn = defaults.bool(forKey: "music")
        claudeSmall = defaults.bool(forKey: "claudeSmall")
        peekOn = defaults.bool(forKey: "peek")
        lyricsOn = defaults.bool(forKey: "lyrics")
        glowOn = defaults.bool(forKey: "glow")
        widgetsOn = defaults.bool(forKey: "widgets")
        eventsOn = defaults.bool(forKey: "events")
        downloadsOn = defaults.bool(forKey: "downloads")
        elearnOn = defaults.bool(forKey: "elearn")
        glowStrength = defaults.double(forKey: "glowStrength")
        city = defaults.string(forKey: "city") ?? ""
        mood = defaults.string(forKey: "mood")
        shelf = (defaults.stringArray(forKey: "shelf") ?? []).filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        todos = Self.fresh(defaults.data(forKey: "todos").flatMap { try? JSONDecoder().decode([Todo].self, from: $0) } ?? [])
    }

    /// Driftlight's settings changed something. Only what differs is set, so nothing redraws for nothing.
    func reload() {
        func take<T: Equatable>(_ p: ReferenceWritableKeyPath<Store, T>, _ v: T) { if self[keyPath: p] != v { self[keyPath: p] = v } }
        take(\.notchOn, defaults.bool(forKey: "notch"))
        take(\.statsOn, defaults.bool(forKey: "stats"))
        take(\.barLayout, defaults.string(forKey: "statsLayout").map(BarLayout.init) ?? .usual)
        take(\.barLabels, defaults.bool(forKey: "statsLabels"))
        take(\.hideInCaptures, defaults.bool(forKey: "hideInCaptures"))
        take(\.hapticsOn, defaults.bool(forKey: "haptics"))
        take(\.musicOn, defaults.bool(forKey: "music"))
        take(\.claudeSmall, defaults.bool(forKey: "claudeSmall"))
        take(\.peekOn, defaults.bool(forKey: "peek"))
        take(\.lyricsOn, defaults.bool(forKey: "lyrics"))
        take(\.glowOn, defaults.bool(forKey: "glow"))
        take(\.widgetsOn, defaults.bool(forKey: "widgets"))
        take(\.eventsOn, defaults.bool(forKey: "events"))
        take(\.downloadsOn, defaults.bool(forKey: "downloads"))
        take(\.elearnOn, defaults.bool(forKey: "elearn"))
        take(\.glowStrength, defaults.double(forKey: "glowStrength"))
        take(\.city, defaults.string(forKey: "city") ?? "")
    }

    var playing: Bool { track?.playing == true }
    var musicShown: Bool { playing && musicOn }
    var runsShown: [Run] { claudeSmall ? [] : runs }  // in the closed notch
    var colors: [NSColor] {
        if playing, !albumColors.isEmpty { return albumColors }
        return wallpaperColors.isEmpty ? [.controlAccentColor] : wallpaperColors
    }
    var accent: Color { Color(nsColor: colors[0]) }
    /// `page`: the notch is open on its Mac page.
    func statsNeed(page: Bool) -> Stats.Need { away ? .nothing : page || statsOpen ? .page : statsOn ? .menuBar : .nothing }
    var glowing: Bool { glowOn && playing && !away && !lowPower }

    func show(_ n: Notice, seconds: Double) {
        notice = n
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { notice = nil }
        }
    }

    /// The text hanging under the notch: a new song's name first, then the lyrics.
    var strip: Strip? {
        if let flash { return flash }
        switch notice {
        case .charging(let percent): return Strip(text: "Charging", detail: "\(percent)%", model: .bolt)
        case .timerDone: return Strip(text: "Time is up", detail: "", model: .bell)
        case .job, nil: break
        }
        guard musicShown else { return nil }
        if peekOn, let peek { return Strip(text: peek.title, detail: peek.artist) }
        return lyricsOn && !windowBelow && line.contains(where: \.isLetter) ? Strip(text: line, detail: "") : nil  // "" and "♪" are gaps
    }

    func peek(at track: Track) {
        peek = track
        peekTask?.cancel()
        peekTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { peek = nil }
        }
    }

    func flash(_ text: String, detail: String = "", bad: Bool = false, seconds: Double = 3, model: Model3D? = nil) {
        flash = Strip(text: text, detail: detail, bad: bad, model: model)
        flashTask?.cancel()
        flashTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { flash = nil }
        }
    }

    /// Finished tasks stay, crossed out, for the rest of the day.
    static func fresh(_ all: [Todo], now: Date = Date()) -> [Todo] { all.filter { $0.doneAt.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? true } }
    var sortedTodos: [Todo] { todos.filter { $0.doneAt == nil } + todos.filter { $0.doneAt != nil } }
    func add(todo text: String) { todos = Self.fresh(todos) + [Todo(text: text)] }
    func toggle(_ t: Todo) {
        guard let i = todos.firstIndex(where: { $0.id == t.id }) else { return }
        todos[i].doneAt = todos[i].doneAt == nil ? Date() : nil
        Haptic.play(.levelChange)
    }

    func startTimer(minutes: Double, label: String = "") {
        timerLabel = label
        let end = Date().addingTimeInterval(minutes * 60)
        timerEnd = end
        timerTask?.cancel()
        timerTask = Task {
            try? await Task.sleep(for: .seconds(minutes * 60), clock: .continuous)
            guard !Task.isCancelled else { return }
            timerEnd = nil
            if !label.isEmpty { flash(label, detail: "now", seconds: 8, model: .bell) }
            NSSound(named: "Glass")?.play()
            show(.timerDone, seconds: 8)
        }
    }

    func stopTimer() { timerTask?.cancel(); timerEnd = nil }
}

struct Strip: Hashable { var text: String, detail: String, bad = false, model: Model3D? = nil }

enum Notice: Equatable { case charging(Int), timerDone, job(ok: Bool) }

// MARK: - Power

struct Battery: Equatable { var percent: Int; var plugged: Bool }

enum Power {
    static func read() -> Battery? {
        let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        for source in IOPSCopyPowerSourcesList(blob).takeRetainedValue() as [CFTypeRef] {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let top = d[kIOPSMaxCapacityKey] as? Int, top > 0 else { continue }
            return Battery(percent: now * 100 / top, plugged: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    @MainActor static func watch() {
        Store.shared.battery = read()
        let source = IOPSNotificationCreateRunLoopSource({ _ in
            MainActor.assumeIsolated {
                let store = Store.shared, new = Power.read()
                guard new != store.battery else { return }
                if let new, new.plugged, store.battery?.plugged == false { store.show(.charging(new.percent), seconds: 3.5) }
                store.battery = new
            }
        }, nil).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }
}

// MARK: - Colours

enum Palette {
    /// Up to 3 vivid, clearly different hues. Same method as Driftlight, so both apps pick the same colours.
    static func from(_ image: CGImage) -> [NSColor] {
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var weight = [Double](repeating: 0, count: 12), hue = weight, sat = weight
        for p in stride(from: 0, to: px.count, by: 4) {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            NSColor(srgbRed: CGFloat(px[p]) / 255, green: CGFloat(px[p + 1]) / 255, blue: CGFloat(px[p + 2]) / 255, alpha: 1)
                .getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            guard s > 0.25, b > 0.25 else { continue }
            let w = Double(s * b), bin = min(11, Int(h * 12))
            weight[bin] += w; hue[bin] += w * Double(h); sat[bin] += w * Double(s)
        }
        guard let top = weight.max(), top > 0 else { return [NSColor(white: 0.92, alpha: 1)] }
        var chosen: [Int] = []
        for b in weight.indices.sorted(by: { weight[$0] > weight[$1] }) where weight[b] >= top * 0.12 && chosen.count < 3 {
            if chosen.allSatisfy({ min(abs($0 - b), 12 - abs($0 - b)) > 1 }) { chosen.append(b) }
        }
        return chosen.map { NSColor(hue: hue[$0] / weight[$0], saturation: min(1, max(0.55, sat[$0] / weight[$0])), brightness: 0.95, alpha: 1) }
    }

    static func thumbnail(_ source: CGImageSource?) -> CGImage? {
        guard let source else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary)
    }
}
