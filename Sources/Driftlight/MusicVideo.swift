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
    /// Set only by looks that draw the video themselves; nothing is copied otherwise.
    var onFrame: ((VideoFrame) -> Void)? { didSet { tap() } }
    private(set) var frame: VideoFrame?
    private var output: AVPlayerItemVideoOutput?
    private var pull: Timer?
    var position: Double { fallback?.lastFrame ?? player.currentTime().seconds }
    var running: Bool { fallback?.running ?? (player.rate != 0) }
    private var ready: NSKeyValueObservation?
    private var displayable: NSKeyValueObservation?
    /// True while there is a real frame to look at. The backdrop stays clear until then, so a loading or finished video never shows as black.
    private(set) var picture = false { didSet { if picture != oldValue { onPicture(picture) } } }
    var onPicture: (Bool) -> Void = { _ in }
    private func checkPicture() { picture = fallback?.hasPicture ?? (!surface.isHidden && surface.isReadyForDisplay) }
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
        surface.isHidden = true
        displayable = surface.observe(\.isReadyForDisplay) { [weak self] _, _ in DispatchQueue.main.async { self?.checkPicture() } }
    }

    /// Starts or stops handing out frames, for whichever decoder is running.
    private func tap() {
        fallback?.onFrame = onFrame == nil ? nil : { [weak self] in self?.hand(VideoFrame($0)) }
        guard onFrame != nil, fallback == nil, let item = player.currentItem else {
            pull?.invalidate(); pull = nil
            if let output { player.currentItem?.remove(output) }
            output = nil
            if onFrame == nil { frame = nil }
            return
        }
        if output.map({ item.outputs.contains($0) }) != true {
            let fresh = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                                                        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
            item.add(fresh)
            output = fresh
        }
        guard pull == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self, self.picture, let output = self.output else { return }
            let now = output.itemTime(forHostTime: CACurrentMediaTime())
            guard output.hasNewPixelBuffer(forItemTime: now), let buffer = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: nil) else { return }
            self.hand(VideoFrame(buffer))
        }
        RunLoop.main.add(timer, forMode: .common)
        pull = timer
    }
    private func hand(_ next: VideoFrame?) {
        guard let next else { return }
        frame = next
        onFrame?(next)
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
            tap()
            ready = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    guard let self, self.player.currentItem === item else { return }
                    if item.status == .failed, let source = self.url {
                        if let decoder = VideoFallback(source), let parent = self.surface.superlayer {
                            self.fallback = decoder
                            decoder.onPicture = { [weak self] in self?.checkPicture() }
                            self.tap()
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
        guard enabled else { player.pause(); return }  // paused: keep the last frame up
        guard let sample, let item = player.currentItem, item.status == .readyToPlay,
              let t = Self.target(seconds: sample.seconds + CACurrentMediaTime() - sample.time,
                                  offset: sample.offset, duration: item.duration.seconds) else {
            if seeking { generation += 1; seeking = false; player.currentItem?.cancelPendingSeeks() }
            player.pause()
            surface.isHidden = true
            checkPicture()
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
                    self.checkPicture()
                    self.player.play()
                }
            }
        } else if player.timeControlStatus == .paused { player.play() }
    }

    /// Stop decoding now but keep the last frame up while the scene fades out.
    func retire() {
        onPicture = { _ in }
        onFrame = nil
        enabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.stop() }
    }

    func stop() {
        generation += 1
        ready = nil; url = nil; sample = nil; seeking = false
        pull?.invalidate(); pull = nil; output = nil; frame = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        fallback?.pause(); fallback?.layer.removeFromSuperlayer(); fallback = nil
        surface.removeFromSuperlayer()
        surface.isHidden = true
        checkPicture()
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
    /// Whether YouTube's own player may appear on the desktop when no local copy could be made.
    var youTubeDesktop: Bool {
        get { defaults.object(forKey: "mvYouTubeDesktop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mvYouTubeDesktop"); select(song) }
    }
    var canSearch: Bool {
        if ["auto", "reel"].contains(LyricStage.lookChoice) {
            let disabled = Set(defaults.stringArray(forKey: "autoOff") ?? [])
            return Look.allCases.contains { $0.usesVideo && !disabled.contains($0.rawValue) }
        }
        return LyricStage.lookChoice == "musicVideo" || Look(rawValue: LyricStage.lookChoice)?.usesVideo == true
    }
    var searching: Bool { discovery != nil }
    var downloading: Bool { temporary?.downloading == true }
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

    /// What to play when there is no downloaded copy: a file or direct stream as it is, YouTube's player only if allowed.
    private func play(_ source: URL) {
        let direct = playbackSource(source)
        if YouTubeClip.id(direct) != nil, !youTubeDesktop { url = nil; failure = "No local copy (YouTube on the desktop is off)" }
        else { url = direct }
    }

    private func useMovie(_ source: URL, for track: VideoSong) {
        if temporaryEnabled, YouTubeClip.id(source) != nil, TemporaryMovie.ytdlp != nil {  // a YouTube link: play a local copy, so lyrics can draw over it
            let own = playbackSource(source)
            if own.isFileURL { temporary?.clear(); url = own; return }
            let store = temporary ?? TemporaryMovie()
            temporary = store
            if store.source == source, let ready = store.ready, FileManager.default.isReadableFile(atPath: ready.path) { url = ready; return }
            if store.source == source && store.downloading { return }
            url = nil  // the wallpaper and lyrics stay as they are until the copy is ready
            store.startYouTube(source) { [weak self] file in
                videoLog("download of \(source.absoluteString): \(file == nil ? "failed" : "ready")")
                guard let self, self.song == track else { return }
                if let file { self.url = file } else { self.play(source) }
                self.onMatch()
            }
            return
        }
        guard temporaryEnabled, source.host == "archive.org" else {
            temporary?.clear()
            play(source)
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
                play(saved)
                guard YouTubeClip.id(saved) != nil, playbackSource(saved) == saved, temporaryEnabled, online, canSearch else { temporary?.clear(); return }
                url = nil; failure = nil  // look for a local copy first
                fallbackLink = saved
            } else { failure = "Linked file is missing" }
        }
        if let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles),
           let match = track.match(files) {
            temporary?.clear(); url = match; failure = nil; return
        }
        videoLog("select \(track.artist) / \(track.title): online \(online), canSearch \(canSearch), look \(LyricStage.lookChoice), failure \(failure ?? "none")")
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
                videoLog("search done for \(track.title): \(found?.absoluteString ?? "nothing"), cancelled \(Task.isCancelled), same song \(self?.song == track)")
                guard !Task.isCancelled, let self, self.song == track else { return }
                self.discovery = nil
                if found == nil, manual, let link = self.fallbackLink { self.useMovie(link, for: track); self.onMatch() }  // no archive copy: fetch the saved YouTube link
                if let found {
                    if self.cache.count > 80 { self.cache.removeAll() }
                    self.cache[cacheKey] = found
                    self.useMovie(found, for: track)
                    self.onMatch()
                }
            } catch {
                videoLog("search error for \(track.title): \(error)")
                guard !Task.isCancelled, let self, self.song == track else { return }
                self.discovery = nil
                if let link = self.fallbackLink { self.useMovie(link, for: track); self.onMatch() }
                else if self.url == nil { self.failure = "Online lookup unavailable" }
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
            play(stream)
            onMatch()
        } else if let fallbackLink, source != fallbackLink {
            temporary?.clear()
            play(fallbackLink)
            onMatch()
        } else { url = nil; failure = "Could not play this video"; onMatch() }
    }
}

extension App {
    /// One line on where the playing song's video stands.
    var videoState: String {
        let library = VideoLibrary.shared
        if !library.enabled { return "Music videos are off" }
        if let failure = library.failure { return failure }
        if let url = library.url { return YouTubeClip.id(url) == nil ? "Playing a local copy" : "Playing from YouTube" }
        return library.searching ? "Searching…" : library.downloading ? "Downloading a local copy…"
            : library.canSearch ? "No matching video" : "Pick Music video mode, or tick a video look in Auto"
    }

    func linkVideoURL() {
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

    func chooseVideo(directory: Bool) {
        let library = VideoLibrary.shared
        let song = library.song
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

    func rescanVideos() { VideoLibrary.shared.refreshSearch(); reloadVideos() }
    func clearVideoFolder() { VideoLibrary.shared.setFolder(nil); reloadVideos() }
    func forgetVideo() {
        if let song = VideoLibrary.shared.song { VideoLibrary.shared.link(nil, to: song); reloadVideos() }
    }
    func shiftVideo(_ step: Double) {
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
    func setSearchKey() {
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
