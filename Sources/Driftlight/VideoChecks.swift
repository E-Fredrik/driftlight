import AppKit
import AVFoundation

func testMusicVideos(_ file: String?) -> Bool {
    var failures = 0
    func check(_ ok: Bool, _ label: String) {
        if !ok { failures += 1; print("FAILED", label) }
    }
    checkTemporaryMovie(check)
    let radio = "https://www.youtube.com/watch?v=HtWjEHbl0Q4&list=RDHtWjEHbl0Q4&start_radio=1&pp=ygUFc3R1Y2ugBwE%3D"
    for input in [radio, radio.replacingOccurrences(of: "&", with: "\\&"),
                  "https://youtu.be/HtWjEHbl0Q4?t=6", "https://youtube.com/shorts/HtWjEHbl0Q4",
                  "https://music.youtube.com/watch?list=123&v=HtWjEHbl0Q4", "https://www.youtube-nocookie.com/embed/HtWjEHbl0Q4"] {
        check(YouTubeClip.parse(input)?.absoluteString == "https://www.youtube.com/watch?v=HtWjEHbl0Q4", "YouTube link normalization")
    }
    for input in ["https://youtube.com/playlist?list=123", "https://youtube.com/watch?v=not_valid",
                  "https://youtube.com/watch?v=1234567890%27", "http://youtu.be/HtWjEHbl0Q4", "https://user@youtube.com/watch?v=HtWjEHbl0Q4"] {
        check(YouTubeClip.parse(input) == nil, "invalid YouTube link")
    }
    check(YouTubeClip.id(URL(string: "https://notyoutube.com/watch?v=HtWjEHbl0Q4")!) == nil, "unrelated host")
    let hls = "https://example.org/show.m3u8?key=a%2Bb&x=1"
    check(YouTubeClip.parse(hls)?.absoluteString == hls, "signed stream preserved")
    check(YouTubeClip.frame(in: CGSize(width: 200, height: 160), top: 10) == nil, "tiny display")
    check(YouTubeClip.html("HtWjEHbl0Q4").contains("cc_load_policy:1"), "YouTube captions requested")
    check(!YouTubeClip.html("HtWjEHbl0Q4", captions: false).contains("cc_load_policy"), "no forced duplicate captions")
    let song = VideoSong(artist: "Björk", title: "Starlight")
    let folder = URL(fileURLWithPath: "/tmp")
    let fileA = folder.appendingPathComponent("Björk - Starlight (Official Music Video).mp4")
    let fileB = folder.appendingPathComponent("Björk - Starlight.mov")
    let wrong = folder.appendingPathComponent("Björk - Starlight Live.mp4")
    check(song.match([wrong, fileA]) == fileA, "match with video suffix")
    check(song.match([fileA, fileB]) == nil, "ambiguous")
    check(song.match([wrong]) == nil, "different recording")
    check(song.match([folder.appendingPathComponent("Other - Starlight.mp4")]) == nil, "different artist")
    check(song.match([folder.appendingPathComponent("Björk - Starlight.mp3")]) == nil, "audio only")
    check(VideoSong(artist: "宇多田ヒカル", title: "光").match([folder.appendingPathComponent("宇多田ヒカル - 光.mov")]) != nil, "Japanese")
    check(VideoSong(artist: "A", title: "B (Live)").id != VideoSong(artist: "A", title: "B").id, "preserve version")
    check(VideoScreen.target(seconds: 5, offset: 3, duration: 60) == 8, "skip video intro")
    check(VideoScreen.target(seconds: 1, offset: -3, duration: 60) == nil, "wait for delayed start")
    check(VideoScreen.target(seconds: 58, offset: 2, duration: 60) == nil, "end of video")
    check(VideoScreen.target(seconds: .nan, offset: 0, duration: 60) == nil, "invalid clock")
    check(VideoScreen.target(seconds: 10, offset: 0, duration: .nan) == 10, "unloaded duration")
    let docs = [
        ["identifier": "clip.1", "title": "Björk - Starlight (Official Video)"],
        ["identifier": "wrong", "title": "Starlight", "creator": "Another band"],
        ["identifier": "wrong2", "title": "Björk - Starlight Live"],
        ["identifier": "../unsafe", "title": "Björk - Starlight"],
        ["identifier": "clip_2", "title": "Starlight", "creator": "Björk"]
    ]
    let results: VideoDiscovery.Object = ["response": ["docs": docs]]
    check(VideoDiscovery.candidates(results, for: song) == ["clip.1", "clip_2"], "strict discovery")
    check(VideoDiscovery.candidates([:], for: song).isEmpty, "malformed response")
    check(VideoDiscovery.query(VideoSong(artist: "", title: "Song")) == nil, "no empty artist")
    check(VideoDiscovery.query(song)?.host == "archive.org", "search endpoint")
    let metadata: VideoDiscovery.Object = ["files": [
        ["name": "wrong.mp4", "length": 348.0],
        ["name": "clip.webm", "length": 210],
        ["name": "private.mp4", "length": 210, "private": "true"],
        ["name": "video sample.mp4", "length": "209.3"],
        ["name": "single.mp4", "length": "212"]
    ]]
    check(VideoDiscovery.movie(metadata, id: "clip.1", duration: 210)?.absoluteString == "https://archive.org/download/clip.1/video%20sample.mp4", "nearest stream")
    check(VideoDiscovery.movie(metadata, id: "clip.1", duration: 99) == nil, "duration mismatch")
    check(VideoDiscovery.movie(metadata, id: "clip.1", duration: 0) == nil, "unknown duration")
    let variants: VideoDiscovery.Object = ["files": [
        ["name": "huge.mp4", "length": 210, "size": "500000000"],
        ["name": "small.mp4", "length": 211, "size": 75000000]
    ]]
    check(VideoDiscovery.movie(variants, id: "clip", duration: 210)?.lastPathComponent == "small.mp4", "prefer bounded copy")
    let track: VideoDiscovery.Object = ["strArtist": song.artist, "strTrack": song.title,
                                         "strMusicVid": radio, "intDuration": "210000"]
    func catalog(_ changes: VideoDiscovery.Object) -> URL? {
        VideoDiscovery.catalogVideo(["track": [track.merging(changes) { _, new in new }]], song: song, duration: 210)
    }
    check(catalog([:])?.absoluteString == "https://www.youtube.com/watch?v=HtWjEHbl0Q4", "catalog radio URL")
    check(catalog(["strArtist": "Other"]) == nil && catalog(["strTrack": "Starlight Live"]) == nil, "wrong recording")
    check(catalog(["intDuration": 300000]) == nil && catalog(["strMusicVid": hls]) == nil, "catalog duration and host")
    func result(_ title: String, channel: String = "Björk", id: String = "HtWjEHbl0Q4") -> VideoDiscovery.Object {
        ["id": ["videoId": id], "snippet": ["title": title, "channelTitle": channel]]
    }
    let rejects = [result("Starlight (Official Video)", channel: "Other"), result("Björk Starlight Cover"),
                   result("Björk Starlight MV", id: "HtWjEHbl0Q4&list=bad"), result("Björk Starlight Live")]
    check(VideoDiscovery.youtubeVideo(["items": rejects], song: song) == nil, "wrong YouTube videos")
    let matches = rejects + [result("Björk - Starlight (Official Music Video)")]
    check(VideoDiscovery.youtubeVideo(["items": matches], song: song) == catalog([:]), "verified title after rejects")
    check(VideoDiscovery.youtubeVideo([:], song: song) == nil, "missing YouTube items")
    for direct in [false, true] {
        let url = VideoDiscovery.videoQuery(VideoSong(artist: "A+B", title: "星 & 夜"), direct: direct)
        check(url?.host == (direct ? "youtube.googleapis.com" : "www.theaudiodb.com"), "provider")
        check(url?.absoluteString.contains("A%2BB") == true, "literal plus sign")
        check(VideoDiscovery.videoQuery(VideoSong(artist: "", title: "Test"), direct: direct) == nil, "missing artist")
        if direct { check(url?.absoluteString.contains("videoEmbeddable=true") == true, "embed filter") }
    }
    let suite = "driftlight.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let library = VideoLibrary(defaults: defaults)
    library.online = false
    library.select(song, seconds: 210)
    let direct = URL(string: "https://example.org/clip.mp4")!
    library.link(direct, to: song)
    library.adjust(3.25)
    check(library.url == direct && library.hasManual, "direct link")
    library.select(VideoSong(artist: "Another band", title: "Starlight"))
    check(library.url == nil && library.offset == 0 && !library.searching, "track change")
    library.select(song)
    check(library.url == direct && library.offset == 3.25, "saved selection")
    library.link(nil, to: song)
    check(library.url == nil && library.offset == 0, "forget selection")
    library.link(URL(string: radio), to: song)
    check(library.url.flatMap(YouTubeClip.id) == "HtWjEHbl0Q4", "old saved radio link")
    library.youTubeDesktop = false
    check(library.url == nil && library.failure != nil, "YouTube stays off the desktop when switched off")
    library.link(direct, to: song)
    check(library.url == direct, "switch does not affect direct movies")
    library.link(URL(string: radio), to: song)
    library.youTubeDesktop = true
    check(library.url.flatMap(YouTubeClip.id) == "HtWjEHbl0Q4", "YouTube allowed again")
    for mode in Backdrop.allCases {
        for look in [Look.film, .videoPop, .videoFocus] {
            let scene = LookScene(videos: library)
            let size = mode == .takeover ? CGSize(width: 2048, height: 1330) : CGSize(width: 1512, height: 982)
            scene.host.frame = CGRect(origin: .zero, size: size)
            let c = LookContext(size: size, insets: NSEdgeInsets(top: 40, left: 0, bottom: 70, right: 0),
                                scale: 2, mode: mode, accent: .systemTeal, palette: [], reduce: false, history: [], cover: nil)
            scene.show(look, c, "星が降る夜", "", [], roman: "Hoshi ga furu yoru", trans: "A night of falling stars", born: CACurrentMediaTime())
            check(scene.video == nil, "YouTube must bypass AVPlayer")
            if mode != .card {
                check(scene.playerFrame == scene.host.bounds, "full screen YouTube by default")
                library.fullYouTube = false
                scene.show(look, c, "星が降る夜", "", [], roman: "Hoshi ga furu yoru", trans: "A night of falling stars", born: CACurrentMediaTime())
                library.fullYouTube = true
            }
            guard let card = scene.host.sublayers?.last,
                  let frame = YouTubeClip.frame(in: card.bounds.size, top: 0, takeoverInsets: mode != .card ? c.insets : nil) else {
                check(false, "missing player layout"); continue
            }
            check(scene.playerFrame == frame, "selected player layout")
            if mode != .card {
                check(card.frame == scene.host.bounds, "video must cover display in wallpaper and takeover")
                check(frame.width > size.width * 0.80, "takeover wastes space")
                check(frame.maxY <= size.height - 40, "notch overlap")
            }
            var rows = 0
            func verify(_ l: CALayer) {
                if let t = l as? LyricText {
                    let r = t.convert(t.bounds.insetBy(dx: t.room, dy: t.room), to: card)
                    check(r.maxY < frame.minY && r.minY >= 0, "player clearance")
                    if t.superlayer?.name == "readings" { rows += 1 }
                }
                l.sublayers?.forEach(verify)
            }
            verify(card)
            check(rows == 2, "YouTube language rows")
            scene.hide()
        }
    }
    let old = ["film", "videoPop", "videoFocus", "neon"]
    check(Set(Look.keepingVideosOff(old)).isSuperset(of: Look.allCases.filter { $0.usesVideo }.map(\.rawValue)), "videos kept out of Auto stay out")
    check(Look.keepingVideosOff(["film", "neon"]) == ["film", "neon"], "someone with a video look in Auto gets the new ones")
    let effects = VideoEffects()
    func flat(_ c: CIColor) -> VideoFrame { VideoFrame(CIContext().createCGImage(CIImage(color: c), from: CGRect(x: 0, y: 0, width: 64, height: 36))!) }
    let red = effects.colour(flat(CIColor(red: 0.8, green: 0.1, blue: 0.1)))
    check(red.map { $0.redComponent > $0.blueComponent } == true, "shot colour")
    check(effects.colour(flat(CIColor(red: 0.82, green: 0.1, blue: 0.12))) == nil, "same shot keeps its colour")
    check(effects.colour(flat(CIColor(red: 0.1, green: 0.1, blue: 0.8))).map { $0.blueComponent > $0.redComponent } == true, "a cut changes it")
    library.link(nil, to: song)
    if let file {
        let screen = VideoScreen()
        let holder = CALayer()
        holder.bounds = CGRect(x: 0, y: 0, width: 800, height: 500)
        let url = URL(fileURLWithPath: file)
        func wait(_ condition: () -> Bool) -> Bool {
            let until = Date().addingTimeInterval(5)
            while !condition() && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return condition()
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let copy = temp.appendingPathComponent("HtWjEHbl0Q4." + url.pathExtension)
        do {
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
            try FileManager.default.copyItem(at: url, to: copy)
            library.link(URL(string: radio), to: song)
            library.setFolder(temp)
            check(library.nativeSource?.standardizedFileURL.path == copy.standardizedFileURL.path, "YouTube ID resolves to local movie")
            let duplicate = temp.appendingPathComponent("Example [HtWjEHbl0Q4].mp4")
            try Data().write(to: duplicate)
            library.select(song)
            check(library.url?.absoluteString == radio, "ambiguous copies retain original link")
            try FileManager.default.removeItem(at: duplicate)
            library.select(song)
            check(library.nativeSource?.standardizedFileURL.path == copy.standardizedFileURL.path, "local playback restored")
        } catch { print(error); return false }
        let scene = LookScene(videos: library)
        let c = LookContext(size: holder.bounds.size, insets: NSEdgeInsets(top: 30, left: 0, bottom: 30, right: 0),
                            scale: 2, mode: .takeover, accent: .systemTeal, palette: [], reduce: false, history: [], cover: nil)
        scene.show(.film, c, "", "", [], born: CACurrentMediaTime())
        let initial = scene.video
        if let backdrop = scene.host.sublayers?.last?.sublayers?.first?.sublayers?.first {
            check(backdrop.frame == holder.bounds, "desktop coverage")
            check(!(backdrop.sublayers ?? []).contains { $0.backgroundColor == NSColor.black.cgColor && $0.frame.width == holder.bounds.width }, "black bars over video")
        } else { check(false, "missing backdrop") }
        check(initial != nil, "instrumental intro")
        initial?.sync(0.3, offset: 0)
        check(wait { (initial?.position ?? 0) > 0.4 }, "plays behind lyrics")
        for look in Look.allCases where look.needsCopy {  // looks drawn from the video's own frames
            scene.show(look, c, "星が降る夜", "", [], roman: "Hoshi ga furu yoru", trans: "A night of falling stars", born: CACurrentMediaTime())
            check(scene.video === initial, "\(look) keeps the same playback")
            initial?.sync(0.6, offset: 0)
            check(wait { initial?.frame != nil }, "\(look) gets frames")
            let backdrop = scene.host.sublayers?.last?.sublayers?.first?.sublayers?.first
            let own = look == .videoLetters || look == .videoPanels
            check(wait { (backdrop?.opacity == 0) == own }, "\(look) backdrop \(own ? "hidden" : "shown")")
        }
        scene.show(.film, c, "Back", "", [], born: CACurrentMediaTime())
        check(initial?.onFrame == nil && initial?.frame == nil, "no frame copies for a plain video look")
        for look in [Look.videoPop, .videoFocus, .film] {
            scene.show(look, c, "星が降る夜", "", [], roman: "Hoshi ga furu yoru", trans: "A night of falling stars", born: CACurrentMediaTime())
            check(scene.video === initial, "continuous playback across looks")
            let layers = scene.host.sublayers?.last?.sublayers?.first?.sublayers ?? []
            let phrase = layers.last { $0.name == "phrase" }
            func countText(_ layer: CALayer) -> Int {
                (layer is LyricText ? 1 : 0) + (layer.sublayers ?? []).map(countText).reduce(0, +)
            }
            check(layers.first !== phrase && (phrase.map(countText) ?? 0) >= 3, "original and both readings above movie")
        }
        var wall = c
        wall.mode = .wallpaper
        for look in [Look.film, .videoPop, .videoFocus] {
            scene.show(look, wall, "Falling asleep", "", [], born: CACurrentMediaTime())
            check(scene.host.sublayers?.last?.frame == holder.bounds && scene.video === initial, "native wallpaper takeover")
        }
        var immersive = wall
        immersive.videoBackdrop = true
        for look in [Look.cadence, .tide, .prism, .hush] {
            scene.show(look, immersive, "Falling asleep", "", [], born: CACurrentMediaTime())
            check(scene.video === initial && initial?.running == true, "persistent native wallpaper")
        }
        scene.show(.hush, wall, "Quiet", "", [], born: CACurrentMediaTime())
        check(scene.host.sublayers?.last?.frame.height == holder.bounds.height - 60, "wallpaper restored")
        check(scene.video == nil && initial?.running == false, "leaving video stops decoding")
        do { try FileManager.default.removeItem(at: copy) } catch { print(error); return false }
        library.select(song)
        check(library.url?.absoluteString == radio, "missing copy restores YouTube link")
        screen.mount(url, in: holder)
        screen.sync(1, offset: 0)
        check(screen.player.isMuted, "muted")
        check(wait { screen.position > 1.05 && screen.position < 2.5 }, "plays from clock")
        print("video decoder", screen.fallback == nil ? "native" : "ffmpeg")
        screen.enabled = false
        check(!screen.running, "pause")
        screen.enabled = true
        screen.sync(3.5, offset: 0.5)
        check(wait { abs(screen.position - 4) < 0.35 }, "seek and offset")
        screen.sync(120, offset: 0)
        check(wait { !screen.running }, "end does not loop")
        screen.stop()
        check(screen.player.currentItem == nil && holder.sublayers?.isEmpty != false, "release")
    }
    let rows = "dQw4w9WgXcQ\t214\tRick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)\tRick Astley\\nXGxIE1hr0w4\t234\tNever Gonna Give You Up | Rick Astley Rocks New Year's Eve - BBC\tBBC\\n7FwDP17XPlk\t214\tRick Astley - Never Gonna Give You Up Lyrics\tAmazing Lyrics\\n".replacingOccurrences(of: "\\\\n", with: "\n")
    let rick = VideoSong(artist: "Rick Astley", title: "Never Gonna Give You Up")
    check(VideoDiscovery.rank(rows, song: rick, duration: 213)?.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "YouTube search picks the official video, not a lyric or TV cut")
    check(VideoDiscovery.rank(rows, song: rick, duration: 400) == nil, "YouTube search rejects a different length")
    let h2h = ["n7kFRxFIPrI\t224\tHearts2Hearts 하츠투하츠 'STYLE' MV\tSMTOWN", "NLjMZJKMOIc\t219\tHearts2Hearts 하츠투하츠 'STYLE' Dance Practice\tHearts2Hearts",
               "Mt0rKB7o8YA\t210\tHearts2Hearts - STYLE (Lyrics)\t7clouds K-pop", "z14Z86oQ-1E\t234\t[Teenieping X Hearts2Hearts] 'STYLE’ MV @hearts2hearts.official\tTeeniepingTV"].joined(separator: "\n")
    check(VideoDiscovery.rank(h2h, song: VideoSong(artist: "Hearts2Hearts", title: "Style"), duration: 224)?.absoluteString == "https://www.youtube.com/watch?v=n7kFRxFIPrI", "Hearts2Hearts Style finds the SMTOWN MV, not the collab or dance practice")
    print("video checks, failures", failures)
    return failures == 0
}

private func checkTemporaryMovie(_ check: (Bool, String) -> Void) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    var space = TemporaryMovie.reserve + TemporaryMovie.limit
    let store = TemporaryMovie(folder: dir, free: { _ in space })
    let target = dir.appendingPathComponent("current.mp4")
    let fm = FileManager.default
    let sample = Data([0, 0, 0, 24] + Array("ftypisom".utf8))
    func removed() -> Bool { store.ready == nil && !fm.fileExists(atPath: target.path) }
    do {
        for size in [-2, 0, TemporaryMovie.limit + 1] {
            check((try? store.begin(Int64(size))) == nil && removed(), "reject invalid size before creating file")
        }
        space = TemporaryMovie.reserve
        check((try? store.begin(12)) == nil && removed(), "low space")
        space += TemporaryMovie.limit
        try store.begin(Int64(TemporaryMovie.limit))
        try store.append(sample)
        store.finish(true)
        check(removed(), "truncated response")
        try store.begin(-1)
        try store.append(sample.prefix(3))
        try store.append(sample.suffix(9))
        store.finish(true)
        check(store.ready == target && (try? Data(contentsOf: target)) == sample, "chunked video")
        let unrelated = dir.appendingPathComponent("my-video.mp4")
        try sample.write(to: unrelated)
        store.clear()
        check(removed() && fm.fileExists(atPath: unrelated.path), "clear only managed copy")
        try store.begin(12)
        check((try? store.append(Data(count: 13))) == nil && store.count == 0, "reject excess bytes")
        store.finish(false)
        try store.begin(-1)
        try store.append(Data(count: 1_000_000))
        space = TemporaryMovie.reserve
        check((try? store.append(sample)) == nil, "available space drops during transfer")
        store.finish(false)
        check(removed(), "failure cleanup")
        space += TemporaryMovie.limit
        try store.begin(-1)
        try store.append(Data("html error page".utf8))
        store.finish(true)
        check(removed(), "reject non movie")
        try store.begin(-1)
        try store.append(sample)
        store.clear()
        check(removed(), "cancel active transfer")
        var rejected = false
        store.start(URL(string: "https://www.youtube.com/watch?v=HtWjEHbl0Q4")!) { rejected = $0 == nil }
        check(rejected && !store.downloading && removed(), "no YouTube download")
    } catch { check(false, "temporary movie test \(error)") }
}
