import AppKit

struct Track: Equatable {
    var app: String        // "Spotify" or "Music"
    var id: String
    var title: String
    var artist: String
    var duration: Double   // seconds, 0 = unknown
    var playing: Bool
    var position: Double   // seconds into the song at `asOf`
    var asOf: Date

    func position(at now: Date) -> Double {
        let p = position + (playing ? now.timeIntervalSince(asOf) : 0)
        return duration > 0 ? min(max(0, p), duration) : max(0, p)
    }

    /// From the notification a player posts when it plays, pauses or changes song. nil = stopped.
    init?(app: String, info: [AnyHashable: Any], now: Date = Date()) {
        guard let state = info["Player State"] as? String, state != "Stopped", let title = info["Name"] as? String else { return nil }
        let ms = (info["Duration"] as? NSNumber ?? info["Total Time"] as? NSNumber)?.doubleValue ?? 0
        let artist = info["Artist"] as? String ?? ""
        self.init(app: app, id: info["Track ID"] as? String ?? "\(title)|\(artist)", title: title, artist: artist,
                  duration: ms / 1000, playing: state == "Playing",
                  position: (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0, asOf: now)
    }

    init(app: String, id: String, title: String, artist: String, duration: Double, playing: Bool, position: Double, asOf: Date) {
        self.app = app; self.id = id; self.title = title; self.artist = artist
        self.duration = duration; self.playing = playing; self.position = position; self.asOf = asOf
    }
}

@MainActor
final class Music: NSObject {
    static let shared = Music()
    private let ids = ["Spotify": "com.spotify.client", "Music": "com.apple.Music"]
    private var artTask: Task<Void, Never>?

    func start() {
        let center = DistributedNotificationCenter.default()
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            center.addObserver(self, selector: #selector(changed(_:)), name: Notification.Name(name), object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(quit(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(sung(_:)), name: Notification.Name("dev.driftlight.line"), object: nil, suspensionBehavior: .deliverImmediately)
        Task { await syncNow() }
    }

    @objc private func changed(_ n: Notification) {
        let app = n.name.rawValue.contains("spotify") ? "Spotify" : "Music"
        let new = Track(app: app, info: n.userInfo ?? [:])
        if let current = Store.shared.track, current.app != app, new?.playing != true { return }  // the other player only takes over by playing
        set(new)
        if new?.playing == true { Task { await syncPosition() } }
    }

    @objc private func sung(_ n: Notification) { Store.shared.line = String((n.object as? String ?? "").prefix(300)) }

    @objc private func quit(_ n: Notification) {
        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == Moods.driftlight { Store.shared.line = "" }
        if let t = Store.shared.track, app?.bundleIdentifier == ids[t.app] { set(nil) }
    }

    private func set(_ new: Track?) {
        let store = Store.shared, old = store.track
        store.track = new
        if let new, new.playing, new.title != old?.title || new.artist != old?.artist { store.peek(at: new) }
        guard new?.id != old?.id || new?.app != old?.app else { return }
        artTask?.cancel()
        store.art = nil; store.albumColors = []
        guard let new else { return }
        artTask = Task { await loadArt(for: new) }
    }

    private func running(_ app: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: ids[app] ?? "").isEmpty  // asking a closed player would open it
    }

    /// The song that was already playing when Halo opened.
    private func syncNow() async {
        for app in ["Spotify", "Music"] where running(app) {
            let script = """
            tell application "\(app)"
            if player state is stopped then return ""
            set t to current track
            return (name of t) & linefeed & (artist of t) & linefeed & ((duration of t) as text) & linefeed & (player state as text) & linefeed & (player position as text)
            end tell
            """
            guard let out = await Self.osascript(script) else { continue }
            let p = out.components(separatedBy: "\n")
            guard p.count == 5, Store.shared.track == nil || p[3] == "playing" else { continue }
            let length = Self.number(p[2])
            set(Track(app: app, id: "\(p[0])|\(p[1])", title: p[0], artist: p[1], duration: app == "Spotify" ? length / 1000 : length,
                      playing: p[3] == "playing", position: Self.number(p[4]), asOf: Date()))
            if p[3] == "playing" { return }
        }
    }

    /// Players do not announce seeking, so ask when the notch opens.
    func syncPosition() async {
        guard let t = Store.shared.track, running(t.app),
              let out = await Self.osascript("tell application \"\(t.app)\" to return (player position as text)") else { return }
        guard Store.shared.track?.id == t.id else { return }
        Store.shared.track?.position = Self.number(out)
        Store.shared.track?.asOf = Date()
    }

    func command(_ verb: String) {  // playpause, next track, previous track
        guard let app = Store.shared.track?.app, running(app) else { return }
        Task { _ = await Self.osascript("tell application \"\(app)\" to \(verb)") }
    }

    func seek(to seconds: Double) {
        guard let app = Store.shared.track?.app, running(app) else { return }
        Store.shared.track?.position = seconds; Store.shared.track?.asOf = Date()
        Task { _ = await Self.osascript("tell application \"\(app)\" to set player position to \(Int(seconds))") }
    }

    /// ponytail: covers for Spotify only. Music hands out raw image data over AppleScript; add it if Music gets used.
    private func loadArt(for t: Track) async {
        guard t.app == "Spotify", let out = await Self.osascript("tell application \"Spotify\" to return artwork url of current track"),
              let url = URL(string: out), url.scheme == "https", let host = url.host, host.hasSuffix(".scdn.co"),
              let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled,
              let image = Palette.thumbnail(CGImageSourceCreateWithData(data as CFData, nil)) else { return }
        Store.shared.art = NSImage(cgImage: image, size: .zero)
        Store.shared.albumColors = Palette.from(image)
    }

    nonisolated static func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    /// Off the main thread: the first call waits for the macOS permission question.
    nonisolated static func osascript(_ source: String) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-e", source]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return done.resume(returning: nil) }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
                done.resume(returning: p.terminationStatus == 0 && !text.isEmpty ? text : nil)
            }
        }
    }
}
