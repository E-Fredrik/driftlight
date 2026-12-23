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
    let h2h = ["n7kFRxFIPrI\t224\tHearts2Hearts 하츠투하츠 'STYLE' MV\tSMTOWN\tTrue\t85473093", "NLjMZJKMOIc\t219\tHearts2Hearts 하츠투하츠 'STYLE' Dance Practice\tHearts2Hearts\tTrue\t7010709",
               "Mt0rKB7o8YA\t210\tHearts2Hearts - STYLE (Lyrics)\t7clouds K-pop\tNA\t298921", "z14Z86oQ-1E\t234\t[Teenieping X Hearts2Hearts] 'STYLE’ MV @hearts2hearts.official\tTeeniepingTV\tNA\t12158180"].joined(separator: "\n")
    check(VideoDiscovery.rank(h2h, song: VideoSong(artist: "Hearts2Hearts", title: "Style"), duration: 224)?.absoluteString == "https://www.youtube.com/watch?v=n7kFRxFIPrI", "Hearts2Hearts Style finds the SMTOWN MV, not the collab or dance practice")
    for r in realResults {
        let got = VideoDiscovery.rank(r.rows, song: VideoSong(artist: r.artist, title: r.title), duration: r.length)?.absoluteString
        check(got == r.want.map { "https://www.youtube.com/watch?v=" + $0 }, "official video of \(r.artist), \(r.title): got \(got ?? "none")")
    }
    check(VideoDiscovery.core("Song (feat. X) - Remastered 2011") == "Song" && VideoDiscovery.core("Anti-Hero") == "Anti-Hero" && VideoDiscovery.core("Style (Taylor's Version)") == "Style (Taylor's Version)", "titles without extras")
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

/// Real YouTube results of 2026-12-23: id, length, title, channel, verified, views.
private let realResults: [(artist: String, title: String, length: Double, want: String?, rows: String)] = [
    ("SEVENTEEN", "Super", 200, "-GQg25oP0S4", #"""
    -GQg25oP0S4	213	SEVENTEEN (세븐틴) '손오공' Official MV	HYBE LABELS and SEVENTEEN	NA	311427872
    MruIgj0yZNE	212	SEVENTEEN Performs 'Super' | #MTVFreshOut	MTV	True	17643229
    FN-DMzQfU-g	573	SEVENTEEN(세븐틴) ‘손오공’ M/V BEHIND THE SCENES	SEVENTEEN	True	2889713
    38dIHkJMtHw	234	Super - SEVENTEEN (세븐틴) [Music Bank] | KBS WORLD TV 230428	KBS WORLD TV	True	15843577
    tFPbzfU5XL4	201	SEVENTEEN Super Lyrics (세븐틴 손오공 가사) (Color Coded Lyrics)	Jaeguchi	True	11947779
    pS57UX6s-xw	186	SEVENTEEN (세븐틴) 'THUNDER' Official MV	HYBE LABELS and SEVENTEEN	NA	88265333
    ThI0pBAbFnk	252	SEVENTEEN (세븐틴) 'MAESTRO' Official MV	HYBE LABELS and SEVENTEEN	NA	116459989
    TiMqP2SU7MA	227	[Choreography Video] SEVENTEEN (세븐틴) - 손오공	SEVENTEEN	True	11680418
    tD__IlATYZY	233	SEVENTEEN(세븐틴) - Super(손오공) @인기가요 inkigayo 20230430	SBSKPOP X INKIGAYO	NA	9244645
    gRnuFC4Ualw	200	SEVENTEEN (세븐틴) 'HOT' Official MV	HYBE LABELS and SEVENTEEN	NA	215964847
    """#),
    ("SEVENTEEN", "Another Song", 200, nil, #"""
    -GQg25oP0S4	213	SEVENTEEN (세븐틴) '손오공' Official MV	HYBE LABELS and SEVENTEEN	NA	311427872
    MruIgj0yZNE	212	SEVENTEEN Performs 'Super' | #MTVFreshOut	MTV	True	17643229
    FN-DMzQfU-g	573	SEVENTEEN(세븐틴) ‘손오공’ M/V BEHIND THE SCENES	SEVENTEEN	True	2889713
    38dIHkJMtHw	234	Super - SEVENTEEN (세븐틴) [Music Bank] | KBS WORLD TV 230428	KBS WORLD TV	True	15843577
    tFPbzfU5XL4	201	SEVENTEEN Super Lyrics (세븐틴 손오공 가사) (Color Coded Lyrics)	Jaeguchi	True	11947779
    pS57UX6s-xw	186	SEVENTEEN (세븐틴) 'THUNDER' Official MV	HYBE LABELS and SEVENTEEN	NA	88265333
    ThI0pBAbFnk	252	SEVENTEEN (세븐틴) 'MAESTRO' Official MV	HYBE LABELS and SEVENTEEN	NA	116459989
    TiMqP2SU7MA	227	[Choreography Video] SEVENTEEN (세븐틴) - 손오공	SEVENTEEN	True	11680418
    tD__IlATYZY	233	SEVENTEEN(세븐틴) - Super(손오공) @인기가요 inkigayo 20230430	SBSKPOP X INKIGAYO	NA	9244645
    gRnuFC4Ualw	200	SEVENTEEN (세븐틴) 'HOT' Official MV	HYBE LABELS and SEVENTEEN	NA	215964847
    """#),
    ("NewJeans", "OMG", 206, "sVTy_wmn5SU", #"""
    sVTy_wmn5SU	220	NewJeans (뉴진스) 'OMG' Official MV (Performance ver.1)	HYBE LABELS	True	444088902
    _ZAgIHmHLdc	394	NewJeans (뉴진스) 'OMG' Official MV	HYBE LABELS	True	44334167
    dgKui19_rU0	226	NewJeans (뉴진스) 'OMG' Official MV (Performance ver.2)	HYBE LABELS	True	7743804
    hc32lb0po9U	213	NewJeans 'OMG' Lyrics (뉴진스 OMG 가사) (Color Coded Lyrics)	Jaeguchi	True	23202984
    7b2Nbr34BW4	233	[단독샷캠4K] 뉴진스 'OMG' 단독샷 별도녹화│NewJeans ONE TAKE STAGE @SBS Inkigayo 230129	SBSKPOP X INKIGAYO	NA	14514857
    _Xs1ZCMfa2Y	221	NewJeans (뉴진스) 'OMG' Dance Practice	NewJeans	True	28611159
    1hcdQixxJdA	228	뉴진스(NewJeans) _ OMG | 1theKILLPO | 원더킬포 | 킬포인트 | 퍼포먼스 | Performance | 4K | 민지 하니 다니엘 해린 혜인	1theK Originals - 원더케이 오리지널	True	37874251
    yKItFB_HPhE	232	OMG - NewJeans (뉴진스) [Music Bank] | KBS WORLD TV 230127	KBS WORLD TV	True	9274723
    eKZzOcgN4AI	225	NewJeans (뉴진스) 'OMG' Official MV (Performance ver.3)	HYBE LABELS	True	3964091
    bnG4zMybLBQ	213	NewJeans OMG Easy Lyrics	Lemonade	True	2047839
    """#),
    ("NewJeans", "OMG", 206, "_ZAgIHmHLdc", #"""
    _ZAgIHmHLdc	394	NewJeans (뉴진스) 'OMG' Official MV	HYBE LABELS	True	44334167
    hc32lb0po9U	213	NewJeans 'OMG' Lyrics (뉴진스 OMG 가사) (Color Coded Lyrics)	Jaeguchi	True	23202984
    7b2Nbr34BW4	233	[단독샷캠4K] 뉴진스 'OMG' 단독샷 별도녹화│NewJeans ONE TAKE STAGE @SBS Inkigayo 230129	SBSKPOP X INKIGAYO	NA	14514857
    _Xs1ZCMfa2Y	221	NewJeans (뉴진스) 'OMG' Dance Practice	NewJeans	True	28611159
    1hcdQixxJdA	228	뉴진스(NewJeans) _ OMG | 1theKILLPO | 원더킬포 | 킬포인트 | 퍼포먼스 | Performance | 4K | 민지 하니 다니엘 해린 혜인	1theK Originals - 원더케이 오리지널	True	37874251
    yKItFB_HPhE	232	OMG - NewJeans (뉴진스) [Music Bank] | KBS WORLD TV 230127	KBS WORLD TV	True	9274723
    bnG4zMybLBQ	213	NewJeans OMG Easy Lyrics	Lemonade	True	2047839
    """#),
    ("ILLIT", "Magnetic", 154, "Vk5-c_v4gMU", #"""
    Vk5-c_v4gMU	189	ILLIT (아일릿) ‘Magnetic’ Official MV	HYBE LABELS	True	386486319
    gCdNHUYP1iE	192	[BE ORIGINAL] ILLIT(아일릿) 'Magnetic' (4K)	STUDIO CHOOM [스튜디오 춤]	True	33746745
    uex8GXGqZv8	161	ILLIT Magnetic Easy Lyrics	Lemonade	True	5861431
    6KIuzXYR16Y	167	ILLIT (아일릿) ‘Magnetic’ Dance Practice (Fix Ver.)	ILLIT	True	41868664
    fUtT_Fja0YM	183	Magnetic - ILLIT (아일릿) [Music Bank] | KBS WORLD TV 240405	KBS WORLD TV	True	7749015
    PFHDkQgGfFI	161	ILLIT - Magnetic (Lyrics)	7clouds K-pop	NA	1292507
    yuOPNwfvfC4	187	ILLIT (아일릿) ‘Magnetic’ @GLITTERDAY IN SEOUL	ILLIT	True	5960193
    ohVNJ2gxsmo	238	ILLIT - Magnetic / THE FIRST TAKE	THE FIRST TAKE	NA	7678769
    """#),
    ("Shawn Mendes", "When You're Gone", 166, "tp4fUH2E8uc", #"""
    tp4fUH2E8uc	182	Shawn Mendes - When You're Gone	Shawn Mendes	True	51649883
    f4qo8lafchw	172	Shawn Mendes - When You're Gone (Official Fan Video)	Shawn Mendes	True	829287
    SmDKmhTU2IA	173	Shawn Mendes - When You're Gone (Lyric Video)	Shawn Mendes	True	2148145
    PNh2ga1wF_Y	189	When You're Gone (Acoustic Video)	Shawn Mendes	True	5250091
    6THINTPNiP8	174	Shawn Mendes - When You’re Gone (Lyrics)	Dan Music	True	4131314
    F8_seZxv8B8	183	When You're Gone - Shawn Mendes - Wonder World Tour 2022 - Seattle, WA	travelsoccerkid1	NA	183701
    -5ZZDOQTo5c	99	Exclusive 1st look at Shawn Mendes' 'When You're Gone' music video l GMA	Good Morning America	True	13517
    fKZZP0NSByk	598	When You’re Gone Premiere Event (Presented By Bose)	Shawn Mendes	True	467665
    """#),
    ("Lahar", "Fallout", 185, nil, #"""
    GH5L5W__pbE	186	Lahar - Fallout (Official Audio)	Lahar	True	2111
    GkuTj7ZSULU	186	Fallout	Lahar	True	2311
    UYDVQWDW1lU	212	Lahar - Bad at Getting Over It (Official Audio)	Lahar	True	15672
    5NIhjjzPS7o	188	Lahar - do u think about me? (Official Audio)	Lahar	True	413269
    18BXgNxXo3E	182	Lahar - Needed You (More Than You Needed Me) (Lyric Video)	Lahar	True	3515
    cjLiE25gHIA	184	Lahar - I Would Die (Official Audio)	Lahar	True	40135
    O0xry1tC_jg	175	Lahar - Lie To Me (Official Audio)	Lahar	True	5342
    HSnhkoWpTzY	240	Lahar - Somebody Else (Official Audio)	Lahar	True	1378
    """#),
    ("Hearts2Hearts", "Style", 184, "n7kFRxFIPrI", #"""
    n7kFRxFIPrI	224	Hearts2Hearts 하츠투하츠 'STYLE' MV	SMTOWN	True	85473093
    NLjMZJKMOIc	219	Hearts2Hearts 하츠투하츠 'STYLE' Dance Practice	Hearts2Hearts	True	7010709
    Mt0rKB7o8YA	210	Hearts2Hearts - STYLE (Lyrics)	7clouds K-pop	NA	298921
    FGBwQeD2FpY	283	'최초 공개' Hearts2Hearts - STYLE #엠카운트다운 EP.893 | Mnet 250619 방송	Mnet K-POP	True	9110775
    vOdWFF_1U2A	234	[MOVE TO PERFORMANCE] Hearts2Hearts(하츠투하츠) - STYLE (4K)	M2	True	7383216
    z14Z86oQ-1E	234	[Teenieping X Hearts2Hearts] 'STYLE’ MV @hearts2hearts.official	TeeniepingTV	NA	12158180
    A_fPVw22gRI	230	[#음중풀캠] Hearts2Hearts (하츠투하츠) – STYLE FullCam | 쇼! 음악중심 | MBC250628 | ENG/JPN Lyrics	MBCkpop	True	703113
    VtHBuYF5jI8	271	'OPENING PERFORMANCE/4K' Hearts2Hearts - STYLE | M COUNTDOWN X MEGA CONCERT | #MCOUNTDOWN EP.931 ...	Mnet K-POP	True	1111292
    """#),
    ("Hearts2Hearts", "RUDE!", 180, "F7sGJVUrkjQ", #"""
    F7sGJVUrkjQ	216	Hearts2Hearts 하츠투하츠 'RUDE!' MV	SMTOWN and Hearts2Hearts	NA	177913973
    zQ-XkGm0zvI	1430	약간 무서운 인형 느낌쓰 내가 널 잡아먹었다악!!! (^❯⩊❮^)⟆.✦ ݁˖ | Hearts2Hearts 하츠투하츠 ’RUDE!’ MV BH2ND #1	Hearts2Hearts	True	504937
    UZ2Z1w7TRds	1761	고백해! 고백해! 고백해! (｡•̀ ,•̀)~✩ | Hearts2Hearts 하츠투하츠 ’RUDE!’ MV BH2ND #2	Hearts2Hearts	True	501942
    i8c1SXtMr2k	21	Hearts2Hearts 하츠투하츠 'RUDE!' Mood Sampler #CARMEN #카르멘	Hearts2Hearts	True	540680
    gQrM7MiidfU	204	(Full Focused) Hearts2Hearts(하츠투하츠) 'RUDE!' (4K) | STUDIO CHOOM ORIGINAL	STUDIO CHOOM [스튜디오 춤]	True	3808473
    QttkpndZXoI	25	Hearts2Hearts 하츠투하츠 'RUDE!' Mood Sampler #STELLA #스텔라	Hearts2Hearts	True	303389
    c330ov8bsxI	229	Hearts2Hearts(하츠투하츠) 'RUDE!' (4K) | STUDIO CHOOM ORIGINAL	STUDIO CHOOM [스튜디오 춤]	True	18669130
    OMyCbdH3KTY	26	Hearts2Hearts 하츠투하츠 'RUDE!' Mood Sampler #JUUN #주은	Hearts2Hearts	True	265379
    """#),
    ("Rick Astley", "Never Gonna Give You Up", 213, "dQw4w9WgXcQ", #"""
    dQw4w9WgXcQ	214	Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)	Rick Astley	True	1848989625
    5SZYz7lZRRI	213	Rick Astley - Never Gonna Give You Up (Official Music Video) (1987)	Super Top Songs	NA	200236
    EbklhzhLzPo	204	Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)	MrUndefeatd	NA	184
    LQ4w9xiHkrY	212	Rick Astley - Never Gonna Give You Up [Remastered In 4K] (Official Music Video)	Enjoy it🤍	NA	27692
    7FwDP17XPlk	214	Rick Astley - Never Gonna Give You Up	Amazing Lyrics	True	1409781
    LM8dsLtUs2A	213	Rick Astley - Never Gonna Give You Up (Official Music Video)	Rick Astley	NA	593
    1-AltLENQGg	213	Rick Astley - Never Gonna Give You Up (Remastered 4K 60fps,AI)	MusRest	NA	34007
    XGxIE1hr0w4	234	Never Gonna Give You Up | Rick Astley Rocks New Year's Eve - BBC	BBC	True	5865924
    """#),
    ("YOASOBI", "アイドル", 213, "ZRtdQ81jPUQ", #"""
    ZRtdQ81jPUQ	226	YOASOBI「アイドル」 Official Music Video	YOASOBI and Echoes	True	707425791
    RzXTe-QfWTw	293	YOASOBI「アイドル」(Idol) from 『YOASOBI ARENA TOUR 2023 "電光石火"』2023.6.4@さいたまスーパーアリーナ	YOASOBI and Echoes	True	100849869
    IvMFMA89Yi8	336	YOASOBI「アイドル」from『劇場版YOASOBI 5th ANNIVERSARY DOME LIVE 2024 "超現実"』	YOASOBI and Echoes	True	33173168
    tXkDWLq0FuY	214	アイドル【YOASOBI】【推しの子／我推的孩子】【中日翻譯】	Shiroi	NA	1216932
    wxNhlCeB9WE	214	YOASOBI - Idol「アイドル」Lyrics Video [Kan/Rom/Eng] Oshi no Ko (推しの子) OP	mimanimi	NA	14803797
    ZwGT1vZ-uaw	289	YOASOBI「アイドル」 (Official Music Video)	Zeus Lyrics	NA	5634
    z-VswRPT2Hs	214	【歌詞付き】アイドル / YOASOBI【高音質】	Ne MUSIC	NA	1239175
    PgBvV9ofjmA	91	【OSHI NO KO】 Non-Credit Opening	TVアニメ【推しの子】公式チャンネル	NA	54161496
    """#),
    ("Taylor Swift", "Blank Space", 231, "e-ORhEE9VVg", #"""
    e-ORhEE9VVg	273	Taylor Swift - Blank Space	Taylor Swift	True	3902008230
    Ew6mlFD6wpo	232	Taylor Swift - Blank Space (Taylor's Version) (Music Video 4K)	Swift Leaks Backup	NA	44486
    PqlwecUBrYs	232	Taylor Swift – Blank Space (Lyrics)	Latin City	True	16536653
    gir8BEqAutk	237	Taylor Swift - Blank Space (Taylor's Version) (Lyric Video)	Taylor Swift	True	29421220
    qMWF8s2QnKc	232	Taylor Swift - Blank Space (Official Video)	CISUM -THE BEST MUSIC	NA	20435
    gmBWziHtstQ	236	Taylor Swift - Blank Space (Taylor’s Version) (4K 60FPS) (Official Video)	AIUpscalia	NA	19419
    2mIBS3fHp6A	232	Taylor Swift - Blank Space (Audio)	Taylor Swift Audios	NA	3549883
    q4YpnOYqKrQ	221	Taylor Swift & Justin Bieber – Blank Space | Office Music Video	Vynpop	NA	39045
    """#),
    ("The Weeknd", "Blinding Lights", 200, "4NRXx6U8ABQ", #"""
    4NRXx6U8ABQ	263	The Weeknd - Blinding Lights (Official Video)	The Weeknd	True	1095796177
    fHI8X4OXluQ	204	The Weeknd - Blinding Lights (Official Audio)	The Weeknd	True	888471872
    XwxLwG2_Sxk	200	The Weeknd - Blinding Lights (Lyrics)	7clouds	True	159313615
    BwX8OS4cegU	201	The Weeknd - Blinding Lights (Lyrics)	7clouds Indie	NA	1867369
    ozSQPSnQOSQ	204	The Weeknd "Blinding Lights" (Music Video)	Pop Stars Inc.	NA	25174104
    ewfdRy5jfF8	199	The Weeknd - Blinding Lights (Live On The 2020 MTV VMAs)	The Weeknd	True	51381588
    GeUGGyNA6B8	221	The Weeknd - Blinding Lights  - Vintage Dance Choreography - Roberto F	Roberto Formentini	NA	58809705
    MlMwMSd-mUY	200	Blinding Lights - The Weeknd | Lirik Terjemahan	MyLyricsBahasa	NA	15257
    """#),
    ("Joji", "Glimpse of Us", 233, "NgsWGfUlwJI", #"""
    NgsWGfUlwJI	235	Joji - Glimpse of Us (Official Video)	Joji	True	80950762
    FvOpPeKSf_4	234	Joji -  Glimpse of Us	88rising	True	231388342
    _x3UltzBxjw	234	Joji - Glimpse Of Us	LatinHype	NA	51874772
    TPiLu7_5NGU	235	Joji – Glimpse of Us | Lirik Lagu Terjemahan	Indolirik	True	3441964
    xuGaLIleROI	234	Joji - Glimpse of Us (Lyrics)	7clouds	True	21782596
    hBoo-spgfhI	277	JOJI - GLIMPSE OF US - VERSI SUNDA (INDONESIAN VERSION) | VIRAL TIKTOK	LUQ MUSIC	NA	2404191
    QulfX3LYxMQ	242	Joji - Glimpse of Us (Unofficial Video)	Ari Elgharsi	NA	120823
    y3xJPmONNpM	236	keshi - Glimpse of Us (Live Performance) | Vevo	keshi	True	5538346
    """#),
    ("NewJeans", "Ditto", 185, "V37TaRdVUQY", #"""
    pSUydWEqKwE	334	NewJeans (뉴진스) 'Ditto' Official MV (side A)	HYBE LABELS	True	68449426
    Km71Rr9K-Bw	190	NewJeans (뉴진스) 'Ditto' Performance Video	NewJeans	True	237792168
    V37TaRdVUQY	277	NewJeans (뉴진스) 'Ditto' Official MV (side B)	HYBE LABELS	True	27425641
    TBx6lToicIs	1607	[Making Jeans] NewJeans (뉴진스) 'Ditto' MV Behind	NewJeans	True	1914483
    sBvD1OhIIsw	186	NewJeans - Ditto (Lyrics)	7clouds K-pop	NA	173027
    wtnGGyCIk64	1353	NewJeans (뉴진스) 'Ditto' MV Reaction	NewJeans	True	3278056
    jUNz-uTF--E	205	[단독샷캠4K] 뉴진스 'Ditto' 단독샷 별도녹화│NewJeans ONE TAKE STAGE @SBS Inkigayo 230115	SBSKPOP X INKIGAYO	NA	34834833
    2mYGh268vmA	194	NewJeans (뉴진스) 'Ditto' Dance Clip	NewJeans	True	3631545
    """#),
    ("Bruno Mars", "Just The Way You Are", 220, "LjhCEhWiKXk", #"""
    LjhCEhWiKXk	237	Bruno Mars - Just The Way You Are (Official Music Video)	Bruno Mars	True	2244965378
    jCehJzyJelY	242	Bruno Mars   Just The Way You Are OFFICIAL VIDEO s	Francisco Barraza	NA	973337
    u7XjPmN-tHw	221	Bruno Mars - Just The Way You Are (Lyrics)	Dan Music	True	58134314
    8Kf2YOzrwCg	32	Bruno Mars - Just The Way You Are (Official Commercial Video)	Bruno Mars	True	1798039
    wEFxQpdjuFw	239	Bruno Mars - Just The Way You Are (Remix) (feat. Lupe Fiasco) (Official Audio)	Bruno Mars	True	7128921
    GBP3KncdwqU	238	Bruno Mars Just the Way You Are [Official Music Video]	Bad Boy Edd	NA	3020
    r-s8R6jQjdc	161	Bruno Mars - The Making Of The Just The Way You Are (Official Video)	Bruno Mars	True	4994865
    6oKiH6IEIi0	237	Bruno Mars - Just The Way You Are (Karaoke) | CantoYo	CantoYo Video Lyrics	True	1296772
    """#),
]
