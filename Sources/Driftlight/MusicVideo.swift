import Security
import UniformTypeIdentifiers
import AppKit
import AVFoundation

struct VideoSong: Equatable {
    let artist: String
    let title: String
    var id: String { [artist, title].map { $0.precomposedStringWithCanonicalMapping.lowercased() }.joined(separator: "\u{1f}") }

    /// Reject alternate versions and ambiguous files rather than guessing from the title alone.
    func match(_ files: [URL]) -> URL? {
        let normalized = VideoDiscovery.normalized
        let expected = normalized(artist + " " + title)
        guard !normalized(artist).isEmpty, !normalized(title).isEmpty else { return nil }
        let matches = files.filter { url in
            guard ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) else { return false }
            let stem = normalized(url.deletingPathExtension().lastPathComponent)
            return ["", " official video", " official music video", " music video", " mv"].contains { stem == expected + $0 }
        }
        return matches.count == 1 ? matches.first : nil
    }
}

/// A single muted decoder per visible video surface. The music player always owns the clock.
final class VideoScreen {
    let player = AVPlayer()
    private let surface = AVPlayerLayer()
    private var url: URL?
    private(set) var fallback: VideoFallback?
    var position: Double { fallback?.lastFrame ?? player.currentTime().seconds }
    var running: Bool { fallback?.running ?? (player.rate != 0) }
    private var ready: NSKeyValueObservation?
    private var sample: (seconds: Double, offset: Double, time: CFTimeInterval)?
    private var seeking = false
    private var generation = 0
    var enabled = true {
        didSet {
            guard oldValue != enabled else { return }
            if enabled { reconcile(force: true) } else { player.pause(); fallback?.pause() }
        }
    }
    init() {
        player.isMuted = true
        player.volume = 0
        player.actionAtItemEnd = .pause
        surface.player = player
        surface.videoGravity = .resizeAspectFill
        surface.masksToBounds = true
    }

    static func target(seconds: Double, offset: Double, duration: Double) -> Double? {
        let position = seconds + offset
        guard position.isFinite, position >= 0, !duration.isFinite || position < duration else { return nil }
        return position
    }

    func mount(_ source: URL, in container: CALayer) {
        if source != url {
            stop()
            url = source
            let item = AVPlayerItem(url: source)
            player.replaceCurrentItem(with: item)
            ready = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    guard let self, self.player.currentItem === item else { return }
                    if item.status == .failed, let source = self.url {
                        if let decoder = VideoFallback(source), let parent = self.surface.superlayer {
                            self.fallback = decoder
                            self.player.pause()
                            self.surface.isHidden = true
                            decoder.layer.frame = parent.bounds
                            parent.insertSublayer(decoder.layer, at: 0)
                        } else { VideoLibrary.shared.failed(source) }
                    }
                    self.reconcile(force: true)
                }
            }
        }
        surface.frame = container.bounds
        if surface.superlayer !== container { container.insertSublayer(surface, at: 0) }
        if let decoder = fallback {
            decoder.layer.frame = container.bounds
            container.insertSublayer(decoder.layer, at: 0)
        }
    }

    func sync(_ seconds: Double, offset: Double) {
        guard url != nil else { return }
        sample = (seconds, offset, CACurrentMediaTime())
        reconcile(force: false)
    }

    private func reconcile(force: Bool) {
        if let fallback, let sample, enabled {
            fallback.sync(sample.seconds + sample.offset + CACurrentMediaTime() - sample.time)
            return
        }
        guard enabled, let sample, let item = player.currentItem, item.status == .readyToPlay,
              let t = Self.target(seconds: sample.seconds + CACurrentMediaTime() - sample.time,
                                  offset: sample.offset, duration: item.duration.seconds) else {
            if seeking { generation += 1; seeking = false; player.currentItem?.cancelPendingSeeks() }
            player.pause()
            surface.isHidden = true
            return
        }
        guard !seeking else { return }
        if force || surface.isHidden || abs(player.currentTime().seconds - t) > 0.32 {
            seeking = true
            let ticket = generation
            let tolerance = CMTime(seconds: 0.06, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] done in
                DispatchQueue.main.async {
                    guard let self, ticket == self.generation else { return }
                    self.seeking = false
                    guard done, self.enabled, self.fallback == nil else { return }
                    self.surface.isHidden = false
                    self.player.play()
                }
            }
        } else if player.timeControlStatus == .paused { player.play() }
    }

    func stop() {
        generation += 1
        ready = nil; url = nil; sample = nil; seeking = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        fallback?.pause(); fallback?.layer.removeFromSuperlayer(); fallback = nil
        surface.removeFromSuperlayer()
        surface.isHidden = true
    }
}

/// Selection is shared across screens, playback is owned by each visible scene.
final class VideoLibrary {
    static let shared = VideoLibrary()
    private let defaults: UserDefaults
    private(set) var song: VideoSong?
    private(set) var url: URL?
    var nativeSource: URL? { url.flatMap { YouTubeClip.id($0) == nil ? $0 : nil } }
    private(set) var offset = 0.0
    private(set) var failure: String?
    private(set) var folder: URL?
    private var temporary: TemporaryMovie?
    private var fallbackLink: URL?
    /// Master switch: off means no search, no download and no video looks at all.
    var enabled: Bool {
        get { defaults.object(forKey: "mvEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mvEnabled"); temporary?.clear(); select(song) }
    }
    var temporaryEnabled: Bool {
        get { defaults.object(forKey: "mvTemporary") as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: "mvTemporary")
            temporary?.clear()
            select(song)
        }
    }
    var transferStatus: String? {
        guard let temporary, temporary.downloading || temporary.ready != nil else { return nil }
        let label = temporary.downloading ? "Downloading" : "Temporary video"
        return String(format: "%@  %.1f MB of 150 MB", label, Double(temporary.count)/1e6)
    }
    private var discovery: Task<Void, Never>?
    private var cache: [String: URL] = [:]
    private var duration: Double = 0
    var onMatch: () -> Void = {}
    var online: Bool {
        get { defaults.object(forKey: "mvOnline") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mvOnline"); select(song) }
    }
    var fullYouTube: Bool {
        get { defaults.object(forKey: "mvFullYouTubeWallpaper") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mvFullYouTubeWallpaper") }
    }
    var canSearch: Bool {
        if ["auto", "reel"].contains(LyricStage.lookChoice) {
            let disabled = Set(defaults.stringArray(forKey: "autoOff") ?? [])
            return Look.allCases.contains { $0.usesVideo && !disabled.contains($0.rawValue) }
        }
        return LyricStage.lookChoice == "musicVideo" || Look(rawValue: LyricStage.lookChoice)?.usesVideo == true
    }
    var searching: Bool { discovery != nil }
    var hasManual: Bool { song.map { defaults.object(forKey: "mvSource." + $0.id) != nil } ?? false }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folder = defaults.url(forKey: "mvFolder")
    }

    // A local copy can carry all three lyric layers. Keep the saved link as a fallback.
    private func playbackSource(_ source: URL) -> URL {
        guard let id = YouTubeClip.id(source), let folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles) else { return source }
        let matches = files.filter { file in
            let stem = file.deletingPathExtension().lastPathComponent
            return (stem == id || stem.hasSuffix("[\(id)]")) &&
                ["mov", "mp4", "m4v"].contains(file.pathExtension.lowercased()) &&
                (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true &&
                FileManager.default.isReadableFile(atPath: file.path)
        }
        return matches.count == 1 ? matches[0] : source
    }

    private func useMovie(_ source: URL, for track: VideoSong) {
        if temporaryEnabled, YouTubeClip.id(source) != nil, TemporaryMovie.ytdlp != nil {  // a YouTube link: fetch a small local copy so lyrics can draw over it
            let store = temporary ?? TemporaryMovie()
            temporary = store
            if store.source == source, let ready = store.ready, FileManager.default.isReadableFile(atPath: ready.path) { url = ready; return }
            if store.source == source && store.downloading { return }
            url = playbackSource(source)
            store.startYouTube(source) { [weak self] file in
                guard let self, self.song == track, let file else { return }
                self.url = file
                self.onMatch()
            }
            return
        }
        guard temporaryEnabled, source.host == "archive.org" else {
            temporary?.clear()
            url = playbackSource(source)
            return
        }
        let store = temporary ?? TemporaryMovie()
        temporary = store
        if store.source == source, let ready = store.ready, FileManager.default.isReadableFile(atPath: ready.path) {
            url = ready
            return
        }
        if store.source == source && store.downloading { return }
        store.start(source) { [weak self] file in
            guard let self, self.song == track else { return }
            self.url = file ?? source
            self.onMatch()
        }
    }

    func select(_ track: VideoSong?, seconds: Double? = nil) {
        discovery?.cancel(); discovery = nil
        guard enabled else { temporary?.clear(); song = track; url = nil; failure = nil; fallbackLink = nil; return }
        if let seconds { duration = seconds } else if track != song { duration = 0 }
        if track != song || !online || !canSearch { temporary?.clear() }
        fallbackLink = nil
        song = track
        url = nil; failure = nil; offset = 0
        guard let track else { return }
        offset = defaults.double(forKey: "mvOffset." + track.id)
        if let saved = defaults.url(forKey: "mvSource." + track.id) {
            if !saved.isFileURL || FileManager.default.isReadableFile(atPath: saved.path) {
                url = playbackSource(saved)
                guard YouTubeClip.id(saved) != nil, url == saved, temporaryEnabled, online, canSearch else { temporary?.clear(); return }
                fallbackLink = saved
            } else { failure = "Linked file is missing" }
        }
        if let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles),
           let match = track.match(files) {
            temporary?.clear(); url = match; failure = nil; return
        }
        guard online, canSearch, failure == nil else { return }
        let cacheKey = track.id + "|" + String(duration) + (fallbackLink == nil ? "" : "|manual")
        if let cached = cache[cacheKey] {
            useMovie(cached, for: track)
            return
        }
        let manual = fallbackLink != nil
        let length = duration
        discovery = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 150_000_000)
                let found: URL?
                if manual { found = try await VideoDiscovery.archive(track, duration: length) }
                else { found = try await VideoDiscovery.search(track, duration: length, key: VideoSearchKey.read()) }
                guard !Task.isCancelled, let self, self.song == track else { return }
                self.discovery = nil
                if found == nil, manual, let link = self.fallbackLink { self.useMovie(link, for: track) }  // no archive copy: fetch the saved YouTube link
                if let found {
                    if self.cache.count > 80 { self.cache.removeAll() }
                    self.cache[cacheKey] = found
                    self.useMovie(found, for: track)
                    self.onMatch()
                }
            } catch {
                guard !Task.isCancelled, let self, self.song == track else { return }
                self.discovery = nil
                if self.url == nil { self.failure = "Online lookup unavailable" }
            }
        }
    }

    func refreshSearch() {
        cache.removeAll()
        select(song)
    }

    func setFolder(_ value: URL?) {
        defaults.set(value, forKey: "mvFolder")
        folder = value
        select(song)
    }

    func link(_ value: URL?, to track: VideoSong) {
        defaults.set(value, forKey: "mvSource." + track.id)
        defaults.removeObject(forKey: "mvOffset." + track.id)
        if song == track { temporary?.clear(); select(track) }
    }

    func adjust(_ seconds: Double) {
        guard let song, seconds.isFinite else { return }
        offset = seconds
        defaults.set(seconds, forKey: "mvOffset." + song.id)
    }

    func failed(_ source: URL) {
        guard source == url else { return }
        if source == temporary?.ready, let stream = temporary?.source {
            temporary?.clear()
            url = stream
            onMatch()
        } else if let fallbackLink, source != fallbackLink {
            temporary?.clear()
            url = fallbackLink
            onMatch()
        } else { failure = "Could not play this video" }
    }
}

extension App {
    func addVideoMenu(to menu: NSMenu) {
        let library = VideoLibrary.shared
        let sub = NSMenu()
        func item(_ label: String, _ selector: Selector?, _ value: Any? = nil) {
            let mi = NSMenuItem(title: label, action: selector, keyEquivalent: "")
            mi.target = self; mi.representedObject = value
            sub.addItem(mi)
        }
        item("Music videos on", #selector(toggleMusicVideos))
        sub.items.last?.state = library.enabled ? .on : .off
        item("Music video mode", #selector(setLook(_:)), "musicVideo")
        sub.items.last?.state = LyricStage.lookChoice == "musicVideo" ? .on : .off
        item("Find YouTube and Internet Archive videos automatically", #selector(toggleVideoSearch))
        sub.items.last?.state = library.online ? .on : .off
        item("Prefer temporary movies for animated lyrics (150 MB max)", #selector(toggleTemporaryMovies))
        sub.items.last?.state = library.temporaryEnabled ? .on : .off
        if let status = library.transferStatus { item(status, nil) }
        item("YouTube search API key…", #selector(setSearchKey))
        item("Full screen YouTube with available captions", #selector(toggleFullYouTube))
        sub.items.last?.state = library.fullYouTube ? .on : .off
        sub.addItem(.separator())
        if let track = library.song {
            item(track.artist + " • " + track.title, nil)
            item(library.failure ?? library.url.flatMap(YouTubeClip.id).map { "YouTube • " + $0 } ?? library.url?.lastPathComponent ?? (library.searching ? "Searching…" : library.canSearch ? "No matching video" : "Pick Auto or a video look to search"), nil)
            if let url = library.url, let id = YouTubeClip.id(url) {
                item("Open on YouTube", #selector(openYouTube(_:)), id)
            }
            item(library.url.flatMap(YouTubeClip.id) != nil ? "Choose local video for lyric overlay…" : "Choose video for this song…", #selector(chooseVideo(_:)), track.id)
            item("Link YouTube or video URL…", #selector(linkVideoURL))
            if library.hasManual { item("Forget manual selection", #selector(forgetVideo)) }
            if library.url != nil {
                item(String(format: "Video timing  %+.2f s", library.offset), nil)
                for step in [-5.0, -0.25, 0, 0.25, 5.0] {
                    item(step == 0 ? "Reset timing" : String(format: "Shift video by %+.2f s", step), #selector(shiftVideo(_:)), step)
                }
            }
        } else { item("Play a song with lyrics enabled to link a video", nil) }
        sub.addItem(.separator())
        item("Choose music video folder…", #selector(chooseVideo(_:)))
        item("Refresh video matches", #selector(rescanVideos))
        if let folder = library.folder {
            item(folder.lastPathComponent, nil)
            item("Stop matching folder", #selector(clearVideoFolder))
        }
        let entry = NSMenuItem(title: "Music videos", action: nil, keyEquivalent: "")
        entry.submenu = sub
        menu.addItem(entry)
    }

    @objc func openYouTube(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String, let url = URL(string: "https://www.youtube.com/watch?v=" + id) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func toggleMusicVideos() {
        VideoLibrary.shared.enabled.toggle()
        reloadVideos()
    }

    @objc func toggleTemporaryMovies() {
        VideoLibrary.shared.temporaryEnabled.toggle()
        reloadVideos()
    }

    @objc func toggleFullYouTube() {
        VideoLibrary.shared.fullYouTube.toggle()
        reloadVideos()
    }

    @objc func toggleVideoSearch() {
        VideoLibrary.shared.online.toggle()
        reloadVideos()
    }

    @objc func linkVideoURL() {
        guard let track = VideoLibrary.shared.song else { return }
        let alert = NSAlert()
        alert.messageText = "Link video for " + track.title
        alert.informativeText = "Paste a YouTube link, direct HTTPS movie or HLS stream. Full screen YouTube uses its own captions when available. For animated lyrics over the picture, choose a local movie or direct stream."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
        alert.accessoryView = field; alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Link video"); alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let source = YouTubeClip.parse(field.stringValue) else {
            let error = NSAlert(); error.messageText = "Enter a YouTube link to one video or a direct HTTPS movie URL."; error.runModal(); return
        }
        VideoLibrary.shared.link(source, to: track)
        reloadVideos()
    }

    @objc func chooseVideo(_ sender: NSMenuItem) {
        let library = VideoLibrary.shared
        let directory = sender.representedObject == nil
        let song = library.song
        guard directory || song?.id == sender.representedObject as? String else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory; panel.canChooseFiles = !directory
        panel.allowsMultipleSelection = false
        if !directory { panel.allowedContentTypes = [.movie] }
        panel.message = directory ? "Use Artist - Title.mp4 or the YouTube video ID followed by .mp4" : "Choose the video for " + (song?.title ?? "")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        if directory { library.setFolder(selected) }
        else if let song { library.link(selected, to: song) }
        reloadVideos()
    }

    func reloadVideos() {
        resetRotation()
        lyrics.redraw()
    }

    @objc func rescanVideos() { VideoLibrary.shared.refreshSearch(); reloadVideos() }
    @objc func clearVideoFolder() { VideoLibrary.shared.setFolder(nil); reloadVideos() }
    @objc func forgetVideo() {
        if let song = VideoLibrary.shared.song { VideoLibrary.shared.link(nil, to: song); reloadVideos() }
    }
    @objc func shiftVideo(_ sender: NSMenuItem) {
        guard let step = sender.representedObject as? Double else { return }
        let library = VideoLibrary.shared
        library.adjust(step == 0 ? 0 : library.offset + step)
        lyrics.syncVideo()
    }
}

private enum VideoSearchKey {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "dev.driftlight.app.youtube",
        kSecAttrAccount as String: "YouTube Data API"
    ]

    static func read() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) -> Bool {
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}

extension App {
    @objc func setSearchKey() {
        let alert = NSAlert()
        alert.messageText = "YouTube Data API v3 key"
        alert.informativeText = "Direct YouTube searches use your Google API quota. Driftlight stores the key in Keychain. Save an empty field to remove it and use catalog links only."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard VideoSearchKey.save(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            let error = NSAlert()
            error.messageText = "Could not update the YouTube key in Keychain."
            error.runModal()
            return
        }
        VideoLibrary.shared.refreshSearch()
        reloadVideos()
    }
}
