import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI
import SystemData

// MARK: - The settings window: the only visible part of Driftlight besides the wallpaper

/// Opens, hides and reopens the window. The app has no Dock or menu bar icon, so there are two ways back in:
/// the shortcut, and opening Driftlight again (`applicationShouldHandleReopen`).
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shortcut = "⌃⌥D"
    private unowned let app: App
    private(set) var window: NSWindow?
    private var hotKey: EventHotKeyRef?
    private(set) var model: SettingsModel?

    init(_ app: App) { self.app = app }

    /// The shortcut, and a menu so that ⌘W, ⌘Q and the editing keys work. The menu only shows while the window is in front.
    func install() {
        let main = NSMenu()
        func submenu(_ items: [(String, Selector, String)]) {
            let m = NSMenu()
            for (title, action, key) in items { m.addItem(withTitle: title, action: action, keyEquivalent: key) }
            let holder = NSMenuItem(); holder.submenu = m; main.addItem(holder)
        }
        submenu([("Hide Window", #selector(NSWindow.performClose(_:)), "w"), ("Quit Driftlight", #selector(NSApplication.terminate(_:)), "q")])
        submenu([("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                 ("Select All", #selector(NSText.selectAll(_:)), "a")])
        main.items.last?.submenu?.title = "Edit"
        NSApp.mainMenu = main

        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, _, me in
            Unmanaged<SettingsWindow>.fromOpaque(me!).takeUnretainedValue().toggle()
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_D), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4452_4654, id: 1),
                                         GetEventDispatcherTarget(), 0, &hotKey)
        if status != noErr { NSLog("Driftlight: shortcut not available (%d)", status) }
    }
    var shortcutWorks: Bool { hotKey != nil }

    /// The tools' half of the window is on screen instead of this one.
    private(set) var handedOver = false

    func toggle() {
        if handedOver { Handoff("hide").send(Handoff.toTools); handedOver = false }
        else if let window, window.isVisible, window.isKeyWindow { window.performClose(nil) } else { show() }
    }

    func show(_ page: SettingsPage? = nil, frame: CGRect? = nil) {
        if window == nil {
            let model = SettingsModel(app)
            let w = EscapableWindow(contentRect: NSRect(origin: .zero, size: UnifiedWindow.usual), styleMask: [.titled], backing: .buffered, defer: false)
            UnifiedWindow.dress(w)
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.moveToActiveSpace]
            w.contentView = NSHostingView(rootView: SettingsView(model: model))
            w.setContentSize(UnifiedWindow.usual)
            w.center()
            w.setFrameAutosaveName("settings")
            w.delegate = self
            window = w; self.model = model
        }
        if let frame, NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) { window?.setFrame(frame, display: true) }
        if let page { model?.page = page }
        model?.watch(true)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if handedOver { handedOver = false; Handoff("hide").send(Handoff.toTools) }
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }  // no focus ring until Tab is pressed
    }

    /// The other half, the notch and the menu bar panel ask for pages here.
    func listen() {
        DistributedNotificationCenter.default().addObserver(forName: Handoff.toDriftlight, object: nil, queue: .main) { [weak self] n in
            guard let self, let h = Handoff(message: n.object) else { return }
            switch h.what {
            case "page": self.show(SettingsPage(rawValue: h.page), frame: h.frame)
            case "shown": self.handedOver = true; self.window?.close()  // the tools' half is up, in the same place
            case "closed": self.handedOver = false
            case "restart": ToolsApp.restart()
            case "quit": NSApp.terminate(nil)
            case "do": self.app.pad(h.page)  // a button or a knock; only these few harmless words mean something
            default: break
            }
        }
    }
    func openTool(_ id: String) { Handoff("page", id, window?.frame).send(Handoff.toTools) }

    func windowWillClose(_ n: Notification) {  // hidden costs nothing: the views and their timer go away
        model?.watch(false)
        model = nil; window = nil
    }
}

private final class EscapableWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case wallpaper = "Wallpaper", lyrics = "Lyrics", looks = "Looks", vinyl = "Vinyl room", videos = "Music videos", sound = "Sound", menuBar = "Menu bar", notch = "Notch", pad = "Control pad", knock = "Knock", tools = "Tools", storage = "Storage", app = "App"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .wallpaper: "photo.fill"; case .lyrics: "quote.bubble.fill"; case .looks: "wand.and.stars"; case .vinyl: "opticaldisc.fill"; case .videos: "film.fill"; case .sound: "waveform"
        case .menuBar: "menubar.rectangle"; case .notch: "rectangle.topthird.inset.filled"; case .pad: "rectangle.and.hand.point.up.left.fill"; case .knock: "hand.tap.fill"; case .tools: "wrench.and.screwdriver.fill"; case .storage: "internaldrive.fill"; case .app: "gearshape.fill"
        }
    }
    /// Words people may search for that are on the page but not in its name.
    var keywords: [String] {
        switch self {
        case .wallpaper: ["Workshop", "Wallpaper Engine", "Steam", "library"]; case .lyrics: ["Romanize", "Translate", "Timing", "screens", "jump", "lock screen"]
        case .looks: ["Auto", "Energy", "Backdrop", "Calm motion", "beat"]; case .vinyl: ["turntable", "record player", "tonearm", "lamp", "album cover", "framing"]; case .videos: ["YouTube", "download", "folder"]; case .sound: ["Karaoke", "vocals", "wave"]
        case .menuBar: ["CPU", "GPU", "memory", "RAM", "temperature", "power", "fan", "network", "names", "columns"]
        case .notch: ["Moods", "eLearn", "weather", "calendar", "haptics", "glow", "widget", "downloads", "screenshots", "playlist", "song title"]
        case .pad: ["trackpad", "gesture", "slider", "volume", "brightness", "buttons", "shapes", "draw", "template", "haptics"]; case .knock: ["palm rest", "tap", "double knock", "accelerometer", "shortcut"]
        case .tools: ["Vorssaint", "icon"]; case .storage: ["System Data", "clean", "delete", "cache", "disk", "Xcode", "simulator"]; case .app: ["login", "battery", "quit", "shortcut", "lock screen"]
        }
    }
    static let sections: [SideSection] = [("Desktop", [Self.wallpaper, .lyrics, .looks, .vinyl, .videos, .sound]), ("Mac", [.menuBar, .notch, .pad, .knock, .storage]), ("Driftlight", [.tools, .app])]
        .map { SideSection(title: $0.0, pages: $0.1.map { SidePage(id: $0.rawValue, title: $0.rawValue, icon: $0.icon, keywords: $0.keywords) }) }
}

/// The window's view of the app. Values are read from the app each time; `changed()` makes the views read them again.
final class SettingsModel: ObservableObject {
    let app: App
    @Published var page = SettingsPage.wallpaper
    @Published private(set) var items: [Item] = []
    @Published private(set) var shelf: [WorkshopItem] = []  // the same wallpapers, described the way the Workshop does
    @Published private(set) var stills: [String: NSImage] = [:]
    private var timer: Timer?

    init(_ app: App) { self.app = app; reload() }

    func changed() { objectWillChange.send() }
    func act(_ body: () -> Void) { body(); changed() }

    /// The song, the video's progress and the login item change by themselves, so look once a second while the window is open.
    func watch(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.changed() }
    }

    func reload() {
        items = Library.items()
        shelf = items.map { it in
            let v = try? it.fileURL.resourceValues(forKeys: [.fileSizeKey]), made = try? it.dir.resourceValues(forKeys: [.creationDateKey]).creationDate
            return WorkshopItem(id: it.dir.lastPathComponent, title: it.title, bytes: v?.fileSize ?? 0, preview: nil, tags: TagGroup.complete(it.tags + [it.type.capitalized]), updated: made)
        }
        for it in items where it.type == "video" {
            Task { @MainActor [weak self] in
                guard let t = try? await AVURLAsset(url: it.fileURL).loadTracks(withMediaType: .video).first, let s = try? await t.load(.naturalSize),
                      let i = self?.shelf.firstIndex(where: { $0.id == it.dir.lastPathComponent }) else { return }
                self?.shelf[i].tags = TagGroup.complete(self!.shelf[i].tags.filter { !TagGroup.resolution.tags.contains($0) } + [TagGroup.resolution(s)])
            }
        }
        for it in items where stills[it.dir.path] == nil {
            Task { @MainActor [weak self] in
                guard let image = await Self.still(it) else { return }
                self?.stills[it.dir.path] = image
                if it.dir == self?.app.current?.dir { Self.savePicture(image) }
            }
        }
    }

    /// The tools' half of the window draws the same sidebar, so it needs the same picture.
    private static func savePicture(_ i: NSImage) {
        guard let cg = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        try? NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: SideList.picture, options: .atomic)
    }

    private static func still(_ it: Item) async -> NSImage? {
        if it.type == "video" {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: it.fileURL))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 1000, height: 1000)
            if let r = try? await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) { return NSImage(cgImage: r.image, size: .zero) }
        }
        return ["preview.jpg", "preview.png", "preview.jpeg", "preview.gif"].lazy.compactMap { NSImage(contentsOf: it.dir.appendingPathComponent($0)) }.first
    }

    func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { self.app.isOn(key) }, set: { v in self.act { self.app.set(key, v) } })
    }
    func bind<T>(_ get: @escaping () -> T, _ set: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: get, set: { v in self.act { set(v) } })
    }

    /// The song's own colour, deep enough for a white switch knob or tick to stand out on it.
    var tint: Color {
        guard let c = LyricStage.palette.first?.usingColorSpace(.sRGB), c.saturationComponent > 0.2 else { return .accentColor }
        return Color(NSColor(hue: c.hueComponent, saturation: max(0.55, c.saturationComponent), brightness: 0.68, alpha: 1))
    }
}

// MARK: - Views

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            UnifiedSidebar(sections: SettingsPage.sections + (ToolsApp.running(ToolsApp.id).isEmpty ? [] : SideList.load(.tools)), selected: model.page.rawValue,
                           picture: model.app.current.flatMap { model.stills[$0.dir.path] }, shortcut: model.app.panel.shortcutWorks ? SettingsWindow.shortcut : nil,
                           pick: { id in if let p = SettingsPage(rawValue: id) { model.page = p } else { model.app.panel.openTool(id) } },
                           hide: { model.app.panel.window?.performClose(nil) })
            VStack(alignment: .leading, spacing: 0) {
                if model.page != .wallpaper { UnifiedTitle(text: model.page.rawValue) }  // the browser fills the page
                Group {
                    switch model.page {
                    case .wallpaper: WallpaperBrowser(model: model)
                    case .lyrics: LyricsPage(model: model)
                    case .looks: LooksPage(model: model)
                    case .vinyl: VinylPage(model: model)
                    case .videos: VideosPage(model: model)
                    case .sound: SoundPage(model: model)
                    case .menuBar: MenuBarPage(model: model)
                    case .notch: NotchPage(model: model)
                    case .pad: PadPage(model: model)
                    case .knock: KnockPage(model: model)
                    case .tools: ToolsPage(model: model)
                    case .storage: StoragePage()
                    case .app: AppPage(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(Color(NSColor.windowBackgroundColor))
        }
        .tint(model.tint)
        .toggleStyle(.switch)
        .ignoresSafeArea()
    }
}

/// The song on now, at the top of the Lyrics page.
private struct NowPlaying: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        if let song = VideoLibrary.shared.song {
            HStack(spacing: 10) {
                if let cover = LyricStage.cover {
                    Image(decorative: cover, scale: 1).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    Text(song.artist).font(.system(size: 12)).opacity(0.85).lineLimit(1)
                }
            }
        } else {
            Text(model.app.isOn("lyrics") ? "Play a song in Spotify or Music to see lyrics on the desktop." : "Lyrics are off.")
                .foregroundStyle(.secondary)
        }
    }
}

/// A switch with an optional line saying what it changes.
struct Switch: View {
    let title: String, note: String?
    @Binding var on: Bool
    init(_ title: String, _ note: String? = nil, _ on: Binding<Bool>) { self.title = title; self.note = note; _on = on }
    var body: some View {
        Toggle(isOn: $on) {
            Text(title)
            if let note { Text(note) }
        }
    }
}

struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { Form { content }.formStyle(.grouped).scrollContentBackground(.hidden).padding(.horizontal, 8) }
}

private struct LyricsPage: View {
    @ObservedObject var model: SettingsModel
    private var app: App { model.app }
    var body: some View {
        SettingsForm {
            Section { NowPlaying(model: model) }
            Section {
                Switch("Show lyrics", nil, model.flag("lyrics"))
                Switch("Romanize", "Adds pinyin, romaji and similar under the line", model.flag("roman"))
                Switch("Translate to English", nil, model.flag("translate"))
                ForEach(app.needed.keys.sorted(), id: \.self) { id in
                    LabeledContent("\(Locale.current.localizedString(forIdentifier: id) ?? id) translation") {
                        Button("Download…") { app.downloadLanguage(id) }
                    }
                }
                Switch("Fill words as they are sung", "Off lights up whole words", model.flag("sweep"))
            }
            Section {
                Picker("Timing", selection: model.bind({ (app.lyrics.offset * 10).rounded() / 10 }, app.setOffset)) {
                    ForEach([-0.3, -0.2, -0.1, 0.0, 0.1, 0.2, 0.3, 0.5], id: \.self) { v in
                        Text(v == 0 ? "In sync with the player" : String(format: "%.1f s %@", abs(v), v > 0 ? "earlier" : "later")).tag(v)
                    }
                }
            }
            Section {
                Switch("Show lyrics on the lock screen", nil, model.flag("lockLyrics"))
                if NSScreen.screens.count > 1 {
                    Switch("Lyrics on every screen", "Off shows them on the main screen only", model.flag("lyricsAll"))
                    if app.isOn("lyricsAll") { Switch("Lyrics jump between screens", "Words fly to the next screen, the way your displays are arranged. Off shows every line on all of them", model.flag("lyricsJump")) }
                    Switch("Same look on every screen", nil, model.flag("lookSync"))
                }
            }
        }
    }
}

private struct LooksPage: View {
    @ObservedObject var model: SettingsModel
    @State private var search = ""
    @State private var single = false  // "One look" was chosen but no look clicked yet
    private var app: App { model.app }
    private static let modes = ["auto", "musicVideo", "reel"]
    private var choice: String { LyricStage.lookChoice }
    private var mode: String { single || !Self.modes.contains(choice) ? "one" : choice }

    private var groups: [(String, [Look])] {
        let all = Look.allCases.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
        return [("Music video", all.filter { $0.usesVideo }), ("Main", all.filter { $0.isCore && !$0.usesVideo }), ("More", all.filter { !$0.isCore })]
            .filter { !$0.1.isEmpty }
    }
    private var explanation: String {
        switch mode {
        case "auto": return "Changes look every few lines. Only ticked looks play."
        case "reel": return "Cuts to a new look every line or two. Only ticked looks play."
        case "musicVideo": return "Plays the song's music video behind the lyrics and rotates the video looks."
        default: return "Every line uses the look you pick."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Mode", selection: Binding(get: { mode }, set: { m in
                    single = m == "one" && Self.modes.contains(choice)
                    if m != "one" { model.act { app.setLook(m) } }
                })) {
                    Text("Auto").tag("auto"); Text("Music video").tag("musicVideo"); Text("Reel edit").tag("reel"); Text("One look").tag("one")
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(explanation).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text("Energy")
                        Picker("Energy", selection: model.bind({ app.d.string(forKey: "style") ?? "auto" }, app.setStyle)) {
                            Text("Match the tempo").tag("auto"); Text("Chill").tag("chill"); Text("Balanced").tag("mid"); Text("Hype").tag("hype")
                        }.labelsHidden().fixedSize()
                    }
                    GridRow {
                        Text("Backdrop")
                        Picker("Backdrop", selection: model.bind({ LyricStage.backdrop }, app.setBackdrop)) {
                            ForEach(Backdrop.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                }
                HStack(spacing: 22) {
                    Toggle("Calm motion", isOn: model.flag("lookCalm")).help("No zoom, flicker or spins")
                    Toggle("Pulse to the beat", isOn: model.flag("lookBeat"))
                    Toggle("Shake and thump", isOn: model.flag("thump"))
                    Toggle("Power hits", isOn: model.flag("powerHits")).help("Short shouted lines like RUDE! slam in big, whatever look is on")
                }
                .toggleStyle(.checkbox)
                if mode != "musicVideo" { picker }
            }
            .padding(.horizontal, 28).padding(.vertical, 10)
        }
    }

    @ViewBuilder private var picker: some View {
        Divider()
        HStack {
            TextField("Find a look", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
            Spacer()
            if mode != "one" {
                Text("\(Look.allCases.count - app.autoOff.intersection(Look.allCases.map(\.rawValue)).count) of \(Look.allCases.count) ticked").foregroundStyle(.secondary)
                Button("Tick all") { model.act { app.setAutoAll(true) } }
                Button("Untick all") { model.act { app.setAutoAll(false) } }
            }
        }
        if groups.isEmpty { Text("No look has that name.").foregroundStyle(.secondary) }
        let off = app.autoOff
        ForEach(groups, id: \.0) { name, looks in
            VStack(alignment: .leading, spacing: 8) {
                Text(name).font(.headline).padding(.top, 4)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 172), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(looks, id: \.self) { look in
                        let on = mode == "one" ? choice == look.rawValue : !off.contains(look.rawValue)
                        Button {
                            model.act { if mode == "one" { single = false; app.setLook(look.rawValue) } else { app.setAuto(look, !on) } }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: mode == "one" ? (on ? "largecircle.fill.circle" : "circle") : (on ? "checkmark.square.fill" : "square"))
                                    .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                Text(look.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 4).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }
}

private struct VinylPage: View {
    @ObservedObject var model: SettingsModel
    private var app: App { model.app }
    var body: some View {
        SettingsForm {
            Section {
                Switch("Vinyl room on the desktop", "Takes the wallpaper's place. The record is the song that plays in Spotify or Music", model.flag("vinylRoom"))
                if RoomArt.folder == nil { Text("The room's pictures are missing from this build. Run build.sh.").foregroundStyle(.orange) }
            } footer: { Text("Without this switch the room still comes up as the Vinyl look, see Looks.") }
            Section {
                Picker("Light", selection: model.bind({ app.vinylLight }, app.setVinylLight)) { Text("With light and dark mode").tag("auto"); Text("Daylight").tag("day"); Text("Lamplight").tag("night") }
                Picker("Framing", selection: model.bind({ VinylRoom.shared.framing }, app.setVinylFraming)) { ForEach(RoomFraming.allCases, id: \.self) { Text($0.title).tag($0) } }
            }
            Section {
                Switch("Use the record player", "Click the record to play or pause, drag the arm to another place in the song, click the lamp for day or night", model.flag("vinylTouch"))
                Switch("Lyrics on the wall", "The same switch as Show lyrics", model.flag("lyrics"))
            }
        }
    }
}

private struct VideosPage: View {
    @ObservedObject var model: SettingsModel
    private var app: App { model.app }
    private var library: VideoLibrary { .shared }
    private func setting(_ path: ReferenceWritableKeyPath<VideoLibrary, Bool>) -> Binding<Bool> {
        model.bind({ library[keyPath: path] }, { library[keyPath: path] = $0; app.reloadVideos() })
    }
    var body: some View {
        SettingsForm {
            Section { Switch("Music videos", "Off means no search, no download and no video looks", setting(\.enabled)) }
            Section("This song") {
                if let song = library.song {
                    LabeledContent(song.title, value: library.transferStatus ?? app.videoState)
                    if library.enabled {
                        HStack {
                            Button("Choose a file…") { model.act { app.chooseVideo(directory: false) } }
                            Button("Paste a link…") { model.act { app.linkVideoURL() } }
                            if library.hasManual { Button("Forget my choice") { model.act { app.forgetVideo() } } }
                            if let id = library.url.flatMap(YouTubeClip.id), let page = URL(string: "https://www.youtube.com/watch?v=" + id) {
                                Button("Open on YouTube") { NSWorkspace.shared.open(page) }
                            }
                        }
                        if library.url != nil {
                            LabeledContent("Video timing") {
                                HStack(spacing: 6) {
                                    ForEach([-5.0, -0.25], id: \.self) { s in Button(String(format: "%+g s", s)) { model.act { app.shiftVideo(s) } } }
                                    Text(String(format: "%+.2f s", library.offset)).monospacedDigit().frame(width: 62)
                                    ForEach([0.25, 5.0], id: \.self) { s in Button(String(format: "%+g s", s)) { model.act { app.shiftVideo(s) } } }
                                    Button("Reset") { model.act { app.shiftVideo(0) } }.disabled(library.offset == 0)
                                }
                            }
                        }
                    }
                } else { Text("Play a song with lyrics on to pick its video.").foregroundStyle(.secondary) }
            }
            Section("Finding videos") {
                Switch("Search online", "YouTube and the Internet Archive", setting(\.online))
                Switch("Download a temporary copy", "Lets lyrics draw over the video. One file, 150 MB at most", setting(\.temporaryEnabled))
                Switch("Play YouTube if the download fails", "Shows YouTube's own player on the desktop", setting(\.youTubeDesktop))
                Switch("Full screen YouTube", "Uses YouTube's captions when it has them", setting(\.fullYouTube))
            }
            .disabled(!library.enabled)
            Section("Your own videos") {
                LabeledContent("Folder") {
                    HStack {
                        Text(library.folder?.lastPathComponent ?? "None").foregroundStyle(.secondary)
                        Button("Choose…") { model.act { app.chooseVideo(directory: true) } }
                        if library.folder != nil { Button("Remove") { model.act { app.clearVideoFolder() } } }
                    }
                }
                LabeledContent("YouTube search key") { Button("Change…") { model.act { app.setSearchKey() } } }
                LabeledContent("Matches") { Button("Search again") { model.act { app.rescanVideos() } } }
            }
            .disabled(!library.enabled)
        }
    }
}

private struct SoundPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        SettingsForm {
            Section {
                Switch("Frequency wave", "A wave under the lyrics that follows the music", model.flag("wave"))
            }
            if #available(macOS 14.2, *) {
                Section {
                    Switch("Karaoke mode", "Turns the singer down. Also turns lyrics on", model.flag("karaoke"))
                    Switch("Remove more vocals", "The music sounds thinner", model.flag("karaokeStrong")).disabled(!model.app.isOn("karaoke"))
                }
            }
        }
    }
}

/// What stands in the menu bar. The notch app draws it.
private struct MenuBarPage: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        SettingsForm {
            Section {
                Switch("Mac stats in the menu bar", "Click them for the full panel with every tool", model.bind({ NotchApp.isOn("stats") }, { on in
                    NotchApp.set("stats", on)
                    if !on { ToolsApp.tell("icon on") }  // or nothing would open the panel any more
                }))
            }
            Section {
                BarEditor(layout: model.bind({ (NotchApp.value("statsLayout") as? String).map(BarLayout.init) ?? .usual }, { NotchApp.set("statsLayout", $0.text as CFString) }),
                          labels: model.bind({ NotchApp.value("statsLabels") as? Bool ?? false }, { NotchApp.set("statsLabels", $0) }))
            } header: { Text("Columns") } footer: { Text("Each line is one column: what is on top, and what is below it. Changes show at once.") }
                .disabled(!NotchApp.isOn("stats"))
        }.disabled(NotchApp.url == nil)
    }
}

private struct NotchPage: View {
    @ObservedObject var model: SettingsModel
    @State private var city = NotchApp.value("city") as? String ?? ""
    private func part(_ key: String, _ def: Bool = true) -> Binding<Bool> { model.bind({ NotchApp.value(key) as? Bool ?? def }, { NotchApp.set(key, $0) }) }
    var body: some View {
        SettingsForm {
            Section {
                Switch("Notch", "Music, shelf, tasks, eLearn, Mac stats and Claude around the MacBook's notch", part("notch"))
                Group {
                    Switch("Widen while music plays", nil, part("music"))
                    Switch("Stay small while Claude works", "Grows only when Claude asks you something", part("claudeSmall", false))
                    Switch("Song title when the song changes", "Drops down under the notch for a moment", part("peek"))
                    Switch("Lyrics under the notch", "Only while no window is there", part("lyrics"))
                    Switch("Finished downloads", nil, part("downloads", false))
                    Switch("Hide in screenshots and recordings", nil, part("hideInCaptures"))
                    Switch("Trackpad haptics", nil, part("haptics"))
                }.disabled(!NotchApp.isOn("notch"))
            } footer: { if NotchApp.url == nil { Text("The notch is not part of this build. Run build.sh.") } }
            Section("Edge glow") {
                Switch("Glow while music plays", nil, part("glow"))
                Slider(value: model.bind({ NotchApp.value("glowStrength") as? Double ?? 0.6 }, { NotchApp.set("glowStrength", $0 as CFNumber) }), in: 0.2...1) { Text("Strength") }.disabled(!NotchApp.isOn("glow"))
            }
            Section {
                Switch("Desktop widget", "Drag it to move it", part("widgets"))
                Group {
                    TextField("City for weather", text: $city, prompt: Text("Empty hides the weather")).onSubmit { model.act { NotchApp.set("city", city.trimmingCharacters(in: .whitespaces) as CFString) } }
                    Switch("Next calendar event", "With a reminder 10 minutes before", part("events", false))
                }.disabled(!NotchApp.isOn("widgets"))
            } header: { Text("Widget") } footer: { Text("Press Return to save the city. It is sent to open-meteo.com to get the weather.") }
            Section {
                Switch("What is due on eLearn", "Checked every 30 minutes, only reads your deadlines", part("elearn"))
                if NotchApp.isOn("elearn") { LabeledContent(NotchApp.value("elearnStatus") as? String ?? "Not checked yet") { Button("Check now") { NotchApp.tell("elearn") } } }
            } header: { Text("eLearn") }
            Section {
                ForEach(Mood.all) { MoodRow(mood: $0, items: model.items) }
                Button("Restore my original look") { NotchApp.tell("restore") }.disabled(NotchApp.value("mood") as? String == nil)
            } header: { Text("Moods") } footer: { Text("A mood changes the wallpaper, dark or light mode, the accent color and, if you add one, the playlist. Some apps show a new accent color only after they reopen.") }
        }.disabled(NotchApp.url == nil)
    }
}

private struct MoodRow: View {
    let mood: Mood, items: [Item]
    @State private var wallpaper = ""
    @State private var playlist = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(mood.name, systemImage: mood.symbol)
                Spacer()
                Picker("Wallpaper for \(mood.name)", selection: Binding(get: { wallpaper }, set: { wallpaper = $0; NotchApp.set("wallpaper.\(mood.id)", $0 as CFString) })) {
                    if wallpaper.isEmpty { Text("None").tag("") }
                    ForEach(items, id: \.dir.lastPathComponent) { Text($0.title).tag($0.dir.lastPathComponent) }
                }.labelsHidden().frame(maxWidth: 200)
                Button("Use") { NotchApp.tell("mood " + mood.id) }
            }
            TextField("Playlist for \(mood.name)", text: Binding(get: { playlist }, set: { playlist = $0; NotchApp.set("playlist.\(mood.id)", $0 as CFString) }), prompt: Text("Spotify playlist link (optional)")).labelsHidden()
                .foregroundStyle(playlist.isEmpty || Mood.playlist(playlist) != nil ? Color.primary : .red)
        }
        .onAppear {
            let saved = NotchApp.value("wallpaper.\(mood.id)") as? String
            wallpaper = items.first { $0.dir.lastPathComponent == saved }?.dir.lastPathComponent ?? items.first { $0.title.localizedCaseInsensitiveContains(mood.keyword) }?.dir.lastPathComponent ?? ""
            playlist = NotchApp.value("playlist.\(mood.id)") as? String ?? ""
        }
    }
}

private struct AppPage: View {
    @ObservedObject var model: SettingsModel
    private var app: App { model.app }
    var body: some View {
        SettingsForm {
            Section {
                Switch("Open at login", "Starts quietly, without this window", model.bind({ app.startsAtLogin }, app.setLogin))
                Switch("Still picture on the lock screen", "Sets your desktop picture to a frame of the wallpaper", model.flag("lockStill"))
            }
            Section("Save power") {
                Switch("Pause on battery", nil, model.flag("pauseOnBattery"))
                Switch("Pause when an app covers the desktop", nil, model.flag("pauseCovered"))
            }
            Section("Opening this window") {
                LabeledContent("From any app", value: app.panel.shortcutWorks ? SettingsWindow.shortcut : "Taken by another app")
                LabeledContent("Or", value: "Open Driftlight again from Spotlight")
            }
            Section {
                LabeledContent {
                    Button("Quit Driftlight") { NSApp.terminate(nil) }
                } label: { Text("Quit"); Text("Stops the wallpaper, the lyrics and the notch. Hiding the window keeps them running") }
            }
        }
    }
}

// MARK: - Check (--test-window <outdir>)

/// Opens every page in the real window, saves a picture of each, and checks hiding, reopening, the shortcut and the switches.
func testSettingsWindow(_ out: URL) -> Never {
    guard Bundle.main.bundleIdentifier == nil else {  // inside the app bundle the switches below would be the user's own settings
        print("run .build/release/Driftlight --test-window, not the app"); exit(2)
    }
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let ns = NSApplication.shared, app = App()
    ns.setActivationPolicy(.accessory)
    app.current = Library.items().first
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what) }
    ns.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["HUSS_DARK"] != nil ? .darkAqua : .aqua)
    Task { @MainActor in
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        app.panel.install()
        check(app.panel.shortcutWorks, "shortcut registered")
        app.panel.show()
        await wait(1.5)
        @MainActor func photo(_ page: SettingsPage, _ name: String) async {
            app.panel.show(page)
            await wait(0.5)
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l\(app.panel.window!.windowNumber)", out.appendingPathComponent(name + ".png").path]
            try? p.run(); p.waitUntilExit()
        }
        for page in SettingsPage.allCases { await photo(page, page.id) }
        VideoLibrary.shared.select(VideoSong(artist: "Artist", title: "A song with quite a long title that wraps"))
        LyricStage.palette = [NSColor(srgbRed: 0.95, green: 0.35, blue: 0.6, alpha: 1)]
        app.setLook("neon")
        await photo(.videos, "Song"); await photo(.looks, "One look")
        app.panel.window?.setContentSize(UnifiedWindow.least); await photo(.wallpaper, "Small")
        app.panel.window?.setContentSize(NSSize(width: 880, height: 620))
        app.setLook("auto"); VideoLibrary.shared.select(nil)

        @MainActor func click(_ x: CGFloat, _ fromTop: CGFloat) async {  // points in the window, through the same path as a real mouse
            guard let w = app.panel.window else { return }
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: w.frame.height - fromTop), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { ns.postEvent(e, atStart: false) }
            }
            await wait(0.4)
        }
        // the wallpaper browser, used with the mouse: tab, wallpaper, filter, reset
        let kept = ["wallpaperTab", "wallpaperFilter", "wallpaperFilterShown", "wallpaperOrder", "wallpaperFolded"]
        for k in kept { app.d.removeObject(forKey: k) }
        app.panel.show(.wallpaper); await wait(0.4)
        await click(420, 35); check(app.d.string(forKey: "wallpaperTab") == "workshop", "clicking Workshop opens it")
        for _ in 0..<16 where Workshop.shared.listing == .loading { await wait(0.5) }
        await wait(9); await photo(.wallpaper, "Browser Workshop")
        await click(300, 181); check(app.d.string(forKey: "wallpaperFilter")?.contains("|Approved") == true, "ticking Approved: \(app.d.string(forKey: "wallpaperFilter") ?? "none")")
        await wait(1); for _ in 0..<16 where Workshop.shared.listing == .loading { await wait(0.5) }
        if !Workshop.shared.items.isEmpty { check(Workshop.shared.items.allSatisfy { $0.tags.contains("Approved") }, "only approved wallpapers") } else { print("     no internet, approved results not seen") }
        await click(320, 125); check(app.d.string(forKey: "wallpaperFilter") == WallFilter().rawValue, "Reset filters")
        await wait(1); for _ in 0..<16 where Workshop.shared.listing == .loading { await wait(0.5) }
        await click(500, 180); await wait(1.5); await photo(.wallpaper, "Browser details")
        await click(610, 75); check(app.d.object(forKey: "wallpaperFilterShown") == nil, "with details open, Filter results brings the filters back")
        await click(500, 180); await wait(0.5)
        app.panel.window?.setContentSize(NSSize(width: 1240, height: 780)); await wait(2); await photo(.wallpaper, "Browser wide")
        app.panel.window?.setContentSize(NSSize(width: 880, height: 620))
        for k in kept { app.d.removeObject(forKey: k) }
        await click(60, 150); check(app.panel.model?.page == .lyrics, "clicking Lyrics opens its page")
        let romanWas = app.isOn("roman")
        await click(828, 183); check(app.isOn("roman") != romanWas, "clicking a switch flips it")
        await click(828, 183); check(app.isOn("roman") == romanWas, "clicking again flips it back")
        await click(60, 590); check(app.panel.window == nil, "clicking Hide window hides it")
        app.panel.show(); await wait(0.5)
        let keys = ["roman", "sweep", "thump", "powerHits", "lookCalm", "lookBeat", "lookSync", "lyricsJump", "pauseOnBattery", "pauseCovered", "lockLyrics", "wave", "karaokeStrong"]
        for k in keys {
            let b = app.panel.model!.flag(k), was = b.wrappedValue
            b.wrappedValue = !was
            let flipped = app.isOn(k) == !was
            b.wrappedValue = was
            check(flipped && app.isOn(k) == was, "switch \(k)")
        }
        app.setAutoAll(false); check(app.autoOff.count == Look.allCases.count, "untick all")
        app.setAuto(.neon, true); check(!app.autoOff.contains("neon") && app.autoOff.contains("film"), "tick one look")
        app.setAutoAll(true); check(app.autoOff.isEmpty, "tick all")
        app.setLook("neon"); check(LyricStage.lookChoice == "neon", "one look")
        app.setLook("auto"); app.setBackdrop(.card); check(LyricStage.backdrop == .card, "backdrop")
        app.setOffset(0.2); check(app.lyrics.offset == 0.2, "timing")
        for k in ["autoOff", "look", "backdrop", "lyricOffset"] + keys { app.d.removeObject(forKey: k) }
        let real = CGPreflightPostEventAccess()
        print("     shortcut test uses", real ? "real key presses" : "the event macOS sends for it (no permission to press keys)")
        func press() {
            if real {
                for down in [true, false] {
                    let k = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_D), keyDown: down)
                    k?.flags = [.maskControl, .maskAlternate]; k?.post(tap: .cghidEventTap)
                }
                return
            }
            var e: EventRef?
            CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &e)
            if let e { SendEventToEventTarget(e, GetEventDispatcherTarget()) }
        }
        app.panel.window?.performClose(nil); await wait(0.3)
        check(app.panel.window == nil && !ns.windows.contains { $0.isVisible && $0.title == "Driftlight" }, "closing hides the window, app still running")
        press(); await wait(0.5)
        check(app.panel.window?.isVisible == true, "shortcut opens it")
        app.panel.window?.cancelOperation(nil); await wait(0.3)
        check(app.panel.window == nil, "Escape hides it")
        _ = app.applicationShouldHandleReopen(ns, hasVisibleWindows: false); await wait(0.3)
        check(app.panel.window?.isVisible == true, "opening the app again shows it")
        check(ns.activationPolicy() == .accessory, "no Dock icon")
        print("settings window, failures", bad)
        fflush(stdout)
        exit(bad == 0 ? 0 : 1)
    }
    ns.run()
    exit(1)
}

// MARK: - Check (--test-switches <outdir>)

/// Live wallpaper and lyrics on and off in every combination, plus pictures of the two pages. No clicks or key presses.
func testSwitches(_ out: URL) -> Never {
    guard Bundle.main.bundleIdentifier == nil else { print("run .build/release/Driftlight --test-switches, not the app"); exit(2) }
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let ns = NSApplication.shared, app = App()
    ns.setActivationPolicy(.accessory)
    app.d.set(false, forKey: "lockStill")  // never touch the real desktop picture
    app.current = Library.items().first { $0.type == "video" }
    var bad = 0
    func check(_ ok: Bool, _ what: String) { if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what) }
    let screens = NSScreen.screens.count
    app.rebuild()
    check(app.windows.count == screens && app.windows.allSatisfy { $0.isOpaque && $0.pv.pl.player != nil }, "both on: wallpaper plays")
    weak var old = app.windows.first?.pv.pl.player
    weak var oldWindow = app.windows.first
    autoreleasepool { app.set("wallpaper", false) }
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    check(app.windows.count == screens && app.windows.allSatisfy { !$0.isOpaque && $0.pv.pl.player == nil }, "wallpaper off: see-through window for lyrics")
    print("     player freed:", old == nil, "window freed:", oldWindow == nil, "still playing:", (old?.rate ?? 0) != 0, "items:", (old as? AVQueuePlayer)?.items().count ?? 0)
    check(old == nil || (old?.rate == 0 && old?.currentItem == nil), "wallpaper off: video stopped and let go")
    func megabytes() -> Double { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return Double(i.phys_footprint) / 1_048_576 }
    func cycle() { for on in [true, false] { autoreleasepool { app.set("wallpaper", on); RunLoop.main.run(until: Date().addingTimeInterval(0.35)) } } }
    for _ in 0..<4 { cycle() }
    let early = megabytes(); for _ in 0..<12 { cycle() }
    let late = megabytes(); print(String(format: "     memory after 4 switches %.0f MB, after 16 %.0f MB", early, late))
    check(late - early < 25, "switching over and over does not pile up memory")
    if let c = app.current { app.select(c) }
    check(app.windows.allSatisfy { $0.pv.pl.player == nil }, "a mood does not switch it back on")
    app.set("lyrics", false); check(app.windows.isEmpty, "both off: no windows at all")
    app.screensChanged(); check(app.windows.isEmpty, "both off: a display change adds none")
    app.set("lyrics", true); check(app.windows.count == screens && app.windows.allSatisfy { !$0.isOpaque }, "lyrics back on alone")
    app.set("lyrics", false); app.set("wallpaper", true); check(app.windows.allSatisfy { $0.isOpaque && $0.pv.pl.player != nil } && app.windows.count == screens, "wallpaper on without lyrics")
    check(NotchApp.url == nil && ToolsApp.url == nil && ToolsApp.state == .missing, "the checks cannot reach the real notch or tools")
    let ours = URL(fileURLWithPath: "/Applications/Driftlight.app/Contents/Helpers/Driftlight Tools.app")
    check(ToolsApp.isOurs(URL(fileURLWithPath: ours.path + "/"), ours: ours) && !ToolsApp.isOurs(URL(fileURLWithPath: "/x/build/Driftlight Tools.app"), ours: ours) && !ToolsApp.isOurs(nil, ours: ours), "only the packed tools count")
    let t0 = Date(timeIntervalSince1970: 1000), many = (0..<4).reduce([Date]()) { e, i in ToolsApp.again(e, now: t0 + Double(i)) }
    check(many.count == 4 && ToolsApp.again(many, now: t0 + 100).count == 1, "tools that keep ending are left alone, for a minute")
    check(ToolsApp.state(packed: true, on: true, running: true, original: true) == .waiting && ToolsApp.state(packed: true, on: true, running: false, original: false) == .stopped
        && ToolsApp.state(packed: true, on: false, running: true, original: false) == .off && ToolsApp.state(packed: true, on: true, running: true, original: false) == .running, "tools never beside the original Vorssaint")
    let model = SettingsModel(app)
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    let h = Handoff("page", "tool:feature(x)", CGRect(x: -10.5, y: 20, width: 920, height: 640))
    check(Handoff(message: h.text) == h && Handoff(message: "shown||") == Handoff("shown"), "handover message survives the trip")
    check(Handoff(message: "page|a|1,2,nan,4")?.frame == nil && Handoff(message: "page|a|1,2,0,4")?.frame == nil && Handoff(message: "page|a|9e9,2,3,4")?.frame == nil && Handoff(message: "page") == nil && Handoff(message: "||") == nil && Handoff(message: nil) == nil, "bad messages do no harm")
    let all = SettingsPage.sections + [SideSection(title: "Windows", pages: [SidePage(id: "tool:a", title: "Window layout", icon: "x", keywords: ["Snap to edges"])])]
    check(all.flatMap(\.pages).count == SettingsPage.allCases.count + 1 && Set(all.flatMap(\.pages).map(\.id)).count == SettingsPage.allCases.count + 1, "every page is in the list once")
    check(SettingsPage.allCases.allSatisfy { NSImage(systemSymbolName: $0.icon, accessibilityDescription: nil) != nil }, "page icons exist")
    check(SideList.filter(all, "karaoke").flatMap(\.pages).map(\.title) == ["Sound"] && SideList.filter(all, "snap edges").flatMap(\.pages).map(\.id) == ["tool:a"] && SideList.filter(all, "zzz").isEmpty && SideList.filter(all, "  ") == all, "search finds what is on a page")
    for page in [SettingsPage.wallpaper, .lyrics, .vinyl, .menuBar, .notch, .pad, .knock, .tools, .storage] {
        model.page = page
        let size = NSRect(origin: .zero, size: page == .pad || page == .knock ? NSSize(width: 920, height: 1500) : UnifiedWindow.usual), w = NSWindow(contentRect: size, styleMask: .borderless, backing: .buffered, defer: false), v = NSHostingView(rootView: SettingsView(model: model))
        w.contentView = v; v.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        if let rep = v.bitmapImageRepForCachingDisplay(in: size) { v.cacheDisplay(in: size, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(page.id + ".png")) }
    }
    app.lyrics.stop(); app.windows.forEach { $0.close() }
    for k in ["wallpaper", "lyrics", "karaoke", "lockStill", "current"] { app.d.removeObject(forKey: k) }
    print("switches, failures", bad); fflush(stdout)
    exit(bad == 0 ? 0 : 1)
}
